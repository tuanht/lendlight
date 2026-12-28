import AppKit
import CableCore
import Network
import os

/// Shows the picture of one Mac at a time, and lets only Macs in that the user allowed.
final class StreamReceiver {
    /// Whoever is on the cable can open connections. Only one of them gets the screen.
    private static let mostSessions = 8

    private let smallWindow: Bool
    private let queue = DispatchQueue(label: "dev.lendlight.receiver.network", qos: .userInteractive)

    // Only used on `queue`.
    private let listener: CableListener
    private var sessions: [ReceiverSession] = []
    fileprivate private(set) var credentials: Credentials

    init(credentials: Credentials, loopback: Bool, smallWindow: Bool) {
        self.credentials = credentials
        self.smallWindow = smallWindow
        listener = CableListener(id: Identity.id(of: credentials.identity.publicKey), loopback: loopback, queue: queue)
    }

    func start() {
        queue.async { [self] in
            listener.onConnection = { [weak self] in self?.accept($0, on: $1) }
            listener.onProblem = { problem in
                log(problem.map { "\($0): macOS doesn't let this app use the local network" } ?? "the local network is allowed again")
            }
            listener.start()
        }
    }

    /// Ends the connections and takes the name off the network.
    func stop() {
        queue.sync {
            sessions.forEach { $0.end("the receiver was stopped") }
            listener.stop()
        }
    }

    private func accept(_ connection: NWConnection, on cable: Cable) {
        guard sessions.count < Self.mostSessions else {
            log("too many connections, refused one from \(connection.endpoint)")
            return connection.cancel()
        }
        let session = ReceiverSession(connection, cable: cable, queue: queue, smallWindow: smallWindow, receiver: self)
        sessions.append(session)
        session.start()
    }

    fileprivate func isBusy(for session: ReceiverSession) -> Bool {
        sessions.contains { $0 !== session && $0.hasScreen }
    }

    /// Call it when `hasScreen` of a session may have changed.
    fileprivate func updateBusy() {
        listener.isBusy = sessions.contains(where: \.hasScreen)
    }

    fileprivate func allowed(_ peer: Peer) {
        guard !credentials.trusted.contains(peer.publicKey) else { return }
        do {
            try credentials.trust(peer)
            log("saved the Mac's key")
        } catch {
            log("cannot save the Mac's key, so this iMac will ask again: \(error)")
        }
    }

    fileprivate func ended(_ session: ReceiverSession) {
        sessions.removeAll { $0 === session }
        updateBusy()
    }
}

/// One connection, from accepting to closing.
private final class ReceiverSession {
    /// A sender may have up to 6 frames under way. Only this many are kept here before decoding, each
    /// up to 44 MB. Nothing more is read meanwhile, so the others wait in the sender.
    private static let mostWaiting = 4
    /// For a Mac that connects and then says nothing. The user's answer may take any time.
    private static let handshakePatience = DispatchTimeInterval.seconds(5)

    private weak var receiver: StreamReceiver?
    private let connection: NWConnection
    private let cable: Cable
    private let smallWindow: Bool

    // Only used on `queue`, the queue of the connection.
    private let queue: DispatchQueue
    /// Only an approved Mac may send more.
    private var decoder = MessageDecoder(limit: 4096)
    /// Nil once the Mac is allowed or refused.
    private var approval: ReceiverApproval?
    private var isAllowed = false
    private var waiting = 0
    private var isReading = false
    private var hasEnded = false
    /// Why this side ends the connection. The other side was told, and whatever still arrives is dropped.
    private var leaving: String?
    private var timer: DispatchSourceTimer?

    // Only used on `work`, where messages are handled in order.
    private let work = DispatchQueue(label: "dev.lendlight.receiver.work", qos: .userInteractive)
    private var picture: PictureView?
    private var order = FrameOrder()
    private var lastNumber: UInt32 = 0
    private var isOver = false

    // Only used on the main thread.
    private var window: PictureWindow?
    private var isClosed = false

    private struct Statistics {
        var frames = 0, tiles = 0
        var decoding = Durations(), copying = Durations(), presenting = Durations()
        var unreported = Durations(), repeats = 0
    }
    private let statistics = OSAllocatedUnfairLock(initialState: Statistics())

    init(_ connection: NWConnection, cable: Cable, queue: DispatchQueue, smallWindow: Bool, receiver: StreamReceiver) {
        self.connection = connection
        self.cable = cable
        self.queue = queue
        self.smallWindow = smallWindow
        self.receiver = receiver
    }

    /// Shows the picture, or the question whether it may.
    var hasScreen: Bool { !hasEnded && (isAllowed || approval?.isAsking == true) }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard self.cable.carries(self.connection) else {
                    return self.end("it does not come over \(self.cable.name)")
                }
                log("connected: \(self.connection.endpoint)")
                self.startHandshake()
                self.read()
            case .waiting(let error), .failed(let error):
                self.end("\(error)")
            default:
                break
            }
        }
        // False when the cable is pulled.
        connection.viabilityUpdateHandler = { [weak self] in if !$0 { self?.end("the cable is gone") } }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.handshakePatience) { [weak self] in
            guard let self, !self.hasScreen, self.leaving == nil else { return }
            self.end("no handshake within 5 seconds")
        }
    }

    /// Call it on `queue`.
    func end(_ reason: String) {
        guard !hasEnded else { return }
        hasEnded = true
        log("connection closed: \(leaving ?? reason)")
        approval?.withdraw()
        approval = nil
        timer?.cancel()
        connection.cancel()
        dropPicture()
        DispatchQueue.main.async { self.closeWindow() }
        receiver?.ended(self)
    }

    private func startHandshake() {
        guard let receiver else { return }
        approval = ReceiverApproval(identity: receiver.credentials.identity, queue: queue) { [weak self] in
            self?.connection.send(content: $0.encoded(), completion: .idempotent)
        } finished: { [weak self] in
            self?.finishHandshake($0)
        }
    }

    private func finishHandshake(_ outcome: ReceiverApproval.Outcome) {
        approval = nil
        switch outcome {
        case .allowed(let peer):
            log("allowed")
            isAllowed = true
            decoder.limit = FramePacket.maxEncodedSize(
                width: PictureView.pixelWidth, height: PictureView.pixelHeight, format: .bgr24)
            startStatistics()
            receiver?.allowed(peer)
        case .refused(let reason):
            leave("refused the Mac: \(reason)", within: .seconds(1))
        }
        receiver?.updateBusy()
    }

    /// Call it after telling the other side. Closing with unread data resets the connection, and the Mac may
    /// then see only that. So keep reading until the Mac closes, which `read` notices.
    private func leave(_ reason: String, within time: DispatchTimeInterval) {
        leaving = reason
        read()
        queue.asyncAfter(deadline: .now() + time) { [weak self] in self?.end("") }
    }

    private func dropPicture() {
        work.async {
            self.isOver = true
            self.picture?.finish()
            self.picture = nil
        }
    }

    @MainActor
    private func closeWindow() {
        isClosed = true
        window?.close()
        window = nil
    }

    private func read() {
        guard !hasEnded, !isReading, leaving != nil || waiting < Self.mostWaiting else { return }
        isReading = true
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.isReading = false
            guard !self.hasEnded else { return }
            do {
                if self.leaving == nil {
                    for message in try data.map({ try self.decoder.append($0) }) ?? [] { try self.pass(message) }
                }
            } catch {
                return self.end("bad data: \(error)")
            }
            // Network.framework can report "Network is down" when the other side only closed.
            if let error { return self.end("\(error)") }
            if isComplete { return self.end("the sender closed it") }
            self.read()
        }
    }

    private func pass(_ message: Message) throws {
        guard leaving == nil else { return }
        if let approval, let receiver {
            try approval.receive(message, trusted: receiver.credentials.trusted, isBusy: receiver.isBusy(for: self))
            return receiver.updateBusy()
        }
        waiting += 1
        work.async { [self] in
            var failure: Error?
            do { try handle(message) } catch { failure = error }
            queue.async { [self] in
                waiting -= 1
                if let failure, leaving == nil { end("bad \(message.type): \(failure)") } else { read() }
            }
        }
    }

    private func handle(_ message: Message) throws {
        guard !isOver else { return }
        switch message.type {
        case .frame:
            try show(try FramePacket(decoding: message.payload))
        case .status:
            guard let expected = try PictureChecksum(decoding: message.payload) else { return }
            // The hash belongs to the picture after exactly this frame.
            guard let picture, order.isComplete, expected.number == lastNumber else { throw WireError.malformed }
            let isEqual = picture.checksum() == expected.hash
            log("frame \(expected.number): \(isEqual ? "match" : "MISMATCH")")
        case .heartbeat:
            break
        case .goodbye:
            queue.async { self.end("the sender said goodbye") }
        default:
            throw WireError.malformed
        }
    }

    private func show(_ packet: FramePacket) throws {
        try order.accept(packet)
        let picture = try self.picture ?? makePicture()
        self.picture = picture
        try picture.apply(packet)
        statistics.withLock { $0.tiles += packet.tiles.count }
        guard order.isComplete else { return }
        // Only now, so that bad data never covers the screen.
        if lastNumber == 0 { DispatchQueue.main.async { self.openWindow(with: picture) } }
        lastNumber = packet.number
    }

    private func makePicture() throws -> PictureView {
        let picture = DispatchQueue.main.sync {
            MTLCreateSystemDefaultDevice().flatMap {
                PictureView(frame: NSRect(x: 0, y: 0, width: 960, height: 540), device: $0)
            }
        }
        guard let picture else { throw NoGraphics() }
        picture.onPresented = { [weak self] number in
            guard let self else { return }
            self.connection.send(content: Message.ack(number).encoded(), completion: .idempotent)
        }
        picture.onStep = { [weak self] step, start, end in
            self?.statistics.withLock {
                switch step {
                case .decoding: $0.decoding.add(from: start, to: end)
                case .copying: $0.copying.add(from: start, to: end)
                case .unreported: $0.unreported.add(from: start, to: end)
                case .repeating: $0.repeats += 1
                case .presenting:
                    $0.presenting.add(from: start, to: end)
                    $0.frames += 1
                }
            }
        }
        return picture
    }

    @MainActor
    private func openWindow(with picture: PictureView) {
        guard !isClosed else { return }
        let window = PictureWindow(picture: picture, isSmall: smallWindow)
        self.window = window
        window.onCloseKey = { [weak self] in self?.closeByUser() }
        window.show()
    }

    /// The goodbye keeps the sender from connecting again at once.
    private func closeByUser() {
        DispatchQueue.main.async { self.closeWindow() }
        queue.async { [self] in
            guard !hasEnded, leaving == nil else { return }
            dropPicture()
            connection.send(content: Message(type: .goodbye, payload: Data()).encoded(), completion: .idempotent)
            leave("closed with Control-Option-Command-D", within: .milliseconds(300))
        }
    }

    private func startStatistics() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let second = self.statistics.withLock { statistics in
                defer { statistics = Statistics() }
                return statistics
            }
            log("\(second.frames) fps, \(second.tiles) tiles, median / highest: decoding \(second.decoding.text), "
                + "copying to the GPU \(second.copying.text), presenting \(second.presenting.text), "
                + "drawn again \(second.repeats) times, answer without a time \(second.unreported.text)")
        }
        timer.resume()
        self.timer = timer
    }
}

private struct NoGraphics: Error {}
