import Foundation
import Network

/// Looks for the server on the cable alone.
private func findService(on cable: Cable) throws -> NWEndpoint {
    let parameters = NWParameters.tcp
    parameters.requiredInterface = cable.interface
    parameters.prohibitedInterfaceTypes = [.wifi]
    let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: parameters)
    let done = DispatchSemaphore(value: 0)
    let queue = DispatchQueue(label: "linktest.browser")
    var found: NWEndpoint?
    var problem: NWError?
    browser.browseResultsChangedHandler = { results, _ in
        if found == nil, let result = results.first {
            found = result.endpoint
            done.signal()
        }
    }
    browser.stateUpdateHandler = { state in
        switch state {
        case .waiting(let error):
            problem = error
        case .failed(let error):
            problem = error
            done.signal()
        default:
            break
        }
    }
    browser.start(queue: queue)
    defer { browser.cancel() }
    _ = done.wait(timeout: .now() + .seconds(stallTimeout))
    return try queue.sync {
        if let found { return found }
        let reason = problem.map { ": \($0)" } ?? " after \(stallTimeout) s (is `linktest serve` running?)"
        throw Failure("no server found on \(cable.name)\(reason)")
    }
}

/// Opens connections to the server, over whichever transport it serves.
private struct Client {
    let cable: Cable
    let address: NWEndpoint
    let sockets: Bool

    init(cable: Cable, sockets: Bool) throws {
        self.cable = cable
        self.sockets = sockets

        // This first connection also turns the service name into an address for plain sockets.
        let service = try findService(on: cable)
        let channel: NetworkChannel
        do {
            channel = try NetworkChannel(NWConnection(to: service, using: tcpParameters(on: cable.interface)))
        } catch {
            throw Failure("a server is advertised on \(cable.name), but \(error) (is `linktest serve` still running?)")
        }
        defer { channel.close() }
        try cable.confirm(channel)
        guard let remote = channel.connection.currentPath?.remoteEndpoint,
              case let .hostPort(host, port) = remote else { throw Failure("cannot tell the server's address") }

        try channel.sendControl(.hello, Request(kind: .find))
        let reply = try channel.receiveControl(Reply.self)
        guard reply.sockets == sockets else {
            throw Failure(reply.sockets ? "the server runs with --sockets, so run needs it too"
                                        : "the server runs without --sockets, so run must not have it")
        }
        address = .hostPort(host: host, port: sockets ? NWEndpoint.Port(rawValue: reply.port)! : port)
    }

    /// Connects and sends the request; returns once the server is ready for it.
    func open(_ request: Request) throws -> Channel {
        let channel: Channel = sockets
            ? try SocketChannel.connect(to: address, interface: cable.name)
            : try NetworkChannel(NWConnection(to: address, using: tcpParameters(on: cable.interface)))
        try cable.confirm(channel)
        try channel.sendControl(.hello, request)
        _ = try channel.receiveControl(Reply.self)
        return channel
    }
}

/// Work on several connections, one thread each. The first error is thrown once all have ended.
private final class Streams {
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var failure: Error?

    init(_ channels: [Channel], _ work: @escaping (Channel) throws -> Void) {
        for channel in channels {
            group.enter()
            Thread.detachNewThread {
                do {
                    try work(channel)
                } catch {
                    self.lock.lock()
                    self.failure = self.failure ?? error
                    self.lock.unlock()
                }
                self.group.leave()
            }
        }
    }

    // Every step a thread takes has its own stall timeout, so this wait ends.
    func wait() throws {
        group.wait()
        if let failure { throw failure }
    }
}

private func open(_ client: Client, _ request: Request) throws -> [Channel] {
    try (0..<request.streams).map { _ in try client.open(request) }
}

/// Returns the speed the server measured.
private func readReport(_ channel: Channel) throws -> Double {
    let reply = try channel.receiveControl(Reply.self)
    if let error = reply.error { throw Failure("server: \(error)") }
    return reply.gigabits
}

private func upload(_ client: Client, streams: Int, seconds: Double) throws -> Double {
    let channels = try open(client, Request(kind: .upload, run: .random(in: .min ... .max), streams: streams))
    defer { channels.forEach { $0.close() } }
    let lock = NSLock()
    var gigabits = 0.0
    let end = now() + seconds
    try Streams(channels) { channel in
        try channel.sendBulk { now() < end }
        // Each stream gets the same total.
        let total = try readReport(channel)
        lock.lock(); defer { lock.unlock() }
        gigabits = total
    }.wait()
    return gigabits
}

private func download(_ client: Client, streams: Int, seconds: Double) throws -> Double {
    let channels = try open(client, Request(kind: .download, streams: streams, seconds: seconds))
    defer { channels.forEach { $0.close() } }
    let lock = NSLock()
    var total = Span()
    try Streams(channels) { channel in
        try channel.sendControl(.hello, Request(kind: .download))
        let span = try channel.measure()
        guard span.bytes % bulkMessageSize == 0 else { throw Failure("the server broke off") }
        lock.lock(); defer { lock.unlock() }
        total.add(span)
    }.wait()
    return try total.gigabits()
}

/// Times 1,000 small round trips, in milliseconds, sorted.
private func ping(_ channel: Channel) throws -> [Double] {
    let message = Data(count: pingSize)
    // Each reply may come just inside the stall timeout, so the whole set has a limit too.
    let deadline = now() + 60
    return try (0..<1000).map { done in
        let start = now()
        guard start < deadline else { throw Failure("only \(done) of 1000 round trips in 60 s") }
        try channel.send(message)
        guard try channel.receiveExactly(pingSize) != nil else { throw Failure("the server closed the ping connection") }
        return (now() - start) * 1000
    }.sorted()
}

private func pingUnderLoad(_ client: Client, streams: Int) throws -> [Double] {
    let pinger = try client.open(Request(kind: .ping))
    defer { pinger.close() }
    let channels = try open(client, Request(kind: .upload, run: .random(in: .min ... .max), streams: streams))
    defer { channels.forEach { $0.close() } }

    let lock = NSLock()
    var stop = false
    func stopped() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return stop
    }
    let load = Streams(channels) { channel in
        try channel.sendBulk { !stopped() }
        _ = try readReport(channel)
    }
    // Long enough for the queues to fill.
    Thread.sleep(forTimeInterval: 0.5)
    let result = Result { try ping(pinger) }
    lock.lock()
    stop = true
    lock.unlock()
    // A load that failed would make these delays meaningless, so its error counts first.
    try load.wait()
    return try result.get()
}

/// Median and 99th percentile by nearest rank.
private func summary(_ sorted: [Double]) -> String {
    func rank(_ percent: Int) -> Double { sorted[(sorted.count * percent + 99) / 100 - 1] }
    return String(format: "median %.3f ms, 99th percentile %.3f ms", rank(50), rank(99))
}

func run(_ options: Options) throws {
    let cable = try Cable.find(loopback: options.loopback)
    let client = try Client(cable: cable, sockets: options.sockets)
    let transport = options.sockets ? "plain sockets" : "Network.framework"
    print("connected on interface \(cable.name) (\(transport), \(options.streams) stream\(options.streams == 1 ? "" : "s"))")

    let toServer = try upload(client, streams: options.streams, seconds: options.seconds)
    print(String(format: "to iMac:          %.2f Gbit/s", toServer))
    let fromServer = try download(client, streams: options.streams, seconds: options.seconds)
    print(String(format: "from iMac:        %.2f Gbit/s", fromServer))

    let pinger = try client.open(Request(kind: .ping))
    let idle = try ping(pinger)
    pinger.close()
    print("delay idle:       \(summary(idle))")
    print("delay under load: \(summary(try pingUnderLoad(client, streams: options.streams)))")
}
