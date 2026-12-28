import Darwin
import Foundation
import Network

/// Adds up the streams of one upload over a single time window.
private final class Tally {
    private let lock = NSLock()
    private let finished = DispatchGroup()
    private var span = Span()
    private var failed = false
    private var unclaimed: Int

    init(streams: Int) {
        unclaimed = streams
        for _ in 0..<streams { finished.enter() }
    }

    /// Returns true once every stream has joined.
    func join() -> Bool {
        unclaimed -= 1
        return unclaimed == 0
    }

    func finish(_ part: Span?) {
        lock.lock()
        if let part, part.bytes % bulkMessageSize == 0 { span.add(part) } else { failed = true }
        lock.unlock()
        finished.leave()
    }

    func total() throws -> Double {
        guard finished.wait(timeout: .now() + .seconds(2 * stallTimeout)) == .success else {
            throw Failure("not every stream finished")
        }
        lock.lock(); defer { lock.unlock() }
        guard !failed else { throw Failure("a stream broke off") }
        return try span.gigabits()
    }
}

private final class Server {
    let cable: Cable
    let sockets: SocketListener?
    private let lock = NSLock()
    private var tallies: [UInt64: Tally] = [:]

    init(cable: Cable, sockets: SocketListener?) {
        self.cable = cable
        self.sockets = sockets
    }

    private func tally(run: UInt64, streams: Int) -> Tally {
        lock.lock(); defer { lock.unlock() }
        let tally = tallies[run] ?? Tally(streams: streams)
        tallies[run] = tally.join() ? nil : tally
        return tally
    }

    func handle(_ channel: Channel) throws {
        let request = try channel.receiveControl(Request.self)
        switch request.kind {
        case .find:
            print("client connected on \(cable.name)")
            try channel.sendControl(.status, Reply(sockets: sockets != nil, port: sockets?.port ?? 0))
        case .upload:
            guard request.streams == 1 || request.streams == 4 else { throw Failure("bad stream count") }
            let tally = tally(run: request.run, streams: request.streams)
            var span: Span?
            do {
                defer { tally.finish(span) }
                try channel.sendControl(.status, Reply())
                span = try channel.measure()
                if span!.bytes % bulkMessageSize != 0 { throw Failure("client disconnected midway") }
            }
            var reply = Reply()
            do { reply.gigabits = try tally.total() } catch { reply.error = "\(error)" }
            try channel.sendControl(.status, reply)
        case .download:
            guard request.seconds > 0, request.seconds <= 3600 else { throw Failure("bad duration") }
            try channel.sendControl(.status, Reply())
            // The client says go once all its streams are connected.
            _ = try channel.receiveControl(Request.self)
            let end = now() + request.seconds
            try channel.sendBulk { now() < end }
        case .ping:
            try channel.sendControl(.status, Reply())
            while let ping = try channel.receiveExactly(pingSize) {
                try channel.send(ping)
            }
            return
        }
        // Closing is left to the client, so that nothing still on its way is thrown away.
        try channel.flush()
        _ = try channel.receiveData(max: 1)
    }

    /// Runs one connection on its own thread. Its errors end only that connection.
    func start(_ open: @escaping () throws -> Channel) {
        Thread.detachNewThread {
            do {
                let channel = try open()
                defer { channel.close() }
                try self.cable.confirm(channel)
                try self.handle(channel)
            } catch {
                print("connection failed: \(error)")
            }
        }
    }
}

func serve(_ options: Options) throws -> Never {
    let cable = try Cable.find(loopback: options.loopback)
    let sockets = options.sockets ? try SocketListener(interface: cable.name) : nil
    let server = Server(cable: cable, sockets: sockets)

    // With --sockets this listener only tells the client where the sockets are.
    let listener = try NWListener(using: tcpParameters(on: cable.interface))
    listener.service = NWListener.Service(type: serviceType)
    listener.newConnectionHandler = { connection in
        server.start { try NetworkChannel(connection) }
    }
    listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
            let transport = sockets.map { "plain sockets, port \($0.port)" } ?? "Network.framework"
            print("serving on interface \(cable.name) (\(transport))")
        case .waiting(let error):
            print("waiting to listen: \(error)")
        case .cancelled:
            // Cancelled only by a signal. Leaving at once leaves the name advertised for a while.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
        case .failed(let error):
            fputs("linktest: cannot listen: \(error)\n", stderr)
            exit(1)
        default:
            break
        }
    }
    listener.start(queue: DispatchQueue(label: "linktest.listener"))

    if let sockets {
        Thread.detachNewThread {
            while true {
                do {
                    let descriptor = try sockets.accept()
                    server.start { try SocketChannel(descriptor: descriptor) }
                } catch {
                    fputs("linktest: \(error)\n", stderr)
                    exit(1)
                }
            }
        }
    }

    let signals = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            print("stopped")
            listener.cancel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        }
        source.resume()
        return source
    }
    withExtendedLifetime(signals) { dispatchMain() }
}
