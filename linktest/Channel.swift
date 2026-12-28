// One connection, over either Network.framework or a plain socket, with calls that block.
import CableCore
import Foundation
import Network

/// No step may hang: this long without progress fails the run.
let stallTimeout = 10
let serviceType = "_lendlighttest._tcp"
let bulkPayload = 16 * 1024 * 1024
let bulkMessageSize = 8 + bulkPayload
let receiveSize = 4 * 1024 * 1024

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func now() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1e9
}

protocol Channel: AnyObject {
    /// The interface the connection really left from or arrived on, which may not be the one asked for.
    var localInterface: String? { get }
    func send(_ data: Data) throws
    /// Returns once everything sent so far has been taken over by the system.
    func flush() throws
    func finishSending() throws
    /// Waits for at least one byte and returns how many came, or 0 at the end of the stream.
    func receive(max: Int, into: ((UnsafeRawBufferPointer) -> Void)?) throws -> Int
    func close()
}

extension Channel {
    func receiveData(max: Int) throws -> Data {
        var data = Data()
        _ = try receive(max: max) { data.append(contentsOf: $0) }
        return data
    }

    /// Returns nil if the peer closed before sending anything.
    func receiveExactly(_ count: Int) throws -> Data? {
        var data = Data()
        while data.count < count {
            let part = try receiveData(max: count - data.count)
            if part.isEmpty {
                if data.isEmpty { return nil }
                throw Failure("connection closed in the middle of a message")
            }
            data.append(part)
        }
        return data
    }

    func sendControl<T: Encodable>(_ type: MessageType, _ value: T) throws {
        try send(Message(type: type, payload: JSONEncoder().encode(value)).encoded())
    }

    /// Both sides take turns with control messages, so nothing can follow one in the same read.
    func receiveControl<T: Decodable>(_ type: T.Type) throws -> T {
        var decoder = MessageDecoder(limit: 4096)
        while true {
            let data = try receiveData(max: 4096)
            if data.isEmpty { throw Failure("connection closed by the other side") }
            if let message = try decoder.append(data).first {
                return try JSONDecoder().decode(T.self, from: message.payload)
            }
        }
    }

    /// Reads to the end of the stream, timing from the first byte to the last.
    func measure() throws -> Span {
        var span = Span()
        while true {
            let count = try receive(max: receiveSize, into: nil)
            if count == 0 { return span }
            let time = now()
            if span.bytes == 0 { span.first = time }
            span.last = time
            span.bytes += count
        }
    }

    /// Sends whole messages until `more` says stop.
    func sendBulk(while more: () -> Bool) throws {
        let message = Message(type: .frame, payload: Data(count: bulkPayload)).encoded()
        // In parts, so that little is ever queued ahead of the other connections (see NetworkChannel).
        let size = (message.count + 15) / 16
        let parts = stride(from: 0, to: message.count, by: size).map {
            message.subdata(in: $0 ..< min($0 + size, message.count))
        }
        repeat {
            for part in parts { try send(part) }
        } while more()
        try finishSending()
    }
}

/// Bytes received, and when the first and last of them arrived.
struct Span {
    var bytes = 0
    var first = Double.infinity
    var last = -Double.infinity

    mutating func add(_ other: Span) {
        bytes += other.bytes
        first = min(first, other.first)
        last = max(last, other.last)
    }

    /// Payload only, in 10^9 bits per second.
    func gigabits() throws -> Double {
        guard bytes >= bulkMessageSize, last > first else { throw Failure("too little data arrived to measure") }
        guard bytes % bulkMessageSize == 0 else { throw Failure("the stream ended in the middle of a message") }
        let payload = bytes / bulkMessageSize * bulkPayload
        return Double(payload) * 8 / 1e9 / (last - first)
    }
}

func tcpParameters(on interface: NWInterface) -> NWParameters {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let parameters = NWParameters(tls: nil, tcp: tcp)
    parameters.requiredInterface = interface
    parameters.prohibitedInterfaceTypes = [.wifi]
    return parameters
}

final class NetworkChannel: Channel {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "linktest.connection", qos: .userInteractive)
    // One send at a time: Network.framework writes all its connections from one thread, and with more
    // queued it went on writing for seconds while the ping connection's reply sat unread.
    private let slot = DispatchSemaphore(value: 1)
    private let lock = NSLock()
    private var failure: NWError?
    private var ended = false

    /// Starts the connection and waits until it is ready.
    init(_ connection: NWConnection) throws {
        self.connection = connection
        let ready = DispatchSemaphore(value: 0)
        var isReady = false
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                isReady = true
                ready.signal()
            case .waiting(let error):
                self?.record(error)
            case .failed(let error):
                self?.record(error)
                ready.signal()
            default:
                break
            }
        }
        connection.start(queue: queue)
        if ready.wait(timeout: .now() + .seconds(stallTimeout)) == .timedOut || !queue.sync(execute: { isReady }) {
            connection.cancel()
            throw Failure("cannot connect: \(recorded.map(String.init(describing:)) ?? "timed out")")
        }
    }

    var localInterface: String? {
        guard let path = connection.currentPath, !path.usesInterfaceType(.wifi),
              case let .hostPort(host, _) = path.localEndpoint else { return nil }
        switch host {
        case .ipv4(let ip): return ip.interface?.name ?? interfaceName(holding: "\(ip)")
        case .ipv6(let ip): return ip.interface?.name ?? interfaceName(holding: "\(ip)")
        default: return nil
        }
    }

    private var recorded: NWError? {
        lock.lock(); defer { lock.unlock() }
        return failure
    }

    private func record(_ error: NWError) {
        lock.lock(); defer { lock.unlock() }
        failure = error
    }

    private func wait(_ semaphore: DispatchSemaphore, _ what: String) throws {
        if semaphore.wait(timeout: .now() + .seconds(stallTimeout)) == .timedOut {
            let error = recorded
            connection.cancel()
            throw Failure("\(what) stalled for \(stallTimeout) s\(error.map { ": \($0)" } ?? "")")
        }
    }

    private func check(_ what: String) throws {
        if let error = recorded { throw Failure("\(what) failed: \(error)") }
    }

    private func submit(_ data: Data?, context: NWConnection.ContentContext) throws {
        try wait(slot, "send")
        connection.send(content: data, contentContext: context, isComplete: true,
                        completion: .contentProcessed { [weak self, slot] error in
            if let error { self?.record(error) }
            slot.signal()
        })
        try check("send")
    }

    func send(_ data: Data) throws {
        try submit(data, context: .defaultMessage)
    }

    func flush() throws {
        try wait(slot, "send")
        slot.signal()
        try check("send")
    }

    func finishSending() throws {
        try submit(nil, context: .finalMessage)
        try flush()
    }

    func receive(max: Int, into: ((UnsafeRawBufferPointer) -> Void)?) throws -> Int {
        // Only a complete stream means the end: an empty read without it is asked again.
        while !ended {
            let done = DispatchSemaphore(value: 0)
            var content: Data?
            var complete = false
            var problem: NWError?
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, isComplete, error in
                content = data
                complete = isComplete
                problem = error
                done.signal()
            }
            try wait(done, "receive")
            ended = complete
            if let content, !content.isEmpty {
                if let into { content.withUnsafeBytes(into) }
                return content.count
            }
            if let problem { throw Failure("receive failed: \(problem)") }
            if !complete { try check("receive") }
        }
        return 0
    }

    func close() {
        connection.cancel()
    }
}
