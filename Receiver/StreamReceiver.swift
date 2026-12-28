import AppKit
import CableCore
import Network
import os

/// Listens on the direct cable and shows the picture of one sender at a time.
///
/// There is no approval yet: until Task 8, any computer at the other end of the cable is accepted.
final class StreamReceiver {
    private let loopback: Bool
    private let smallWindow: Bool
    private let queue = DispatchQueue(label: "dev.lendlight.receiver.network", qos: .userInteractive)

    // Only used on `queue`.
    private var cable: Cable?
    private var listener: NWListener?
    private var session: ReceiverSession?
    private var timer: DispatchSourceTimer?
    private var lastStatus = ""

    init(loopback: Bool, smallWindow: Bool) {
        self.loopback = loopback
        self.smallWindow = smallWindow
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 2, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.followCable() }
        timer.resume()
        queue.async { self.timer = timer }
    }

    /// Ends the connection and takes the name off the network.
    func stop() {
        queue.sync {
            timer?.cancel()
            session?.end("the receiver was stopped")
            listener?.cancel()
        }
    }

    /// Cables come and go, and each time the interface can be another one.
    private func followCable() {
        guard session == nil else { return }
        let found = Cable.find(loopback: loopback)
        if found?.interface != cable?.interface {
            listener?.cancel()
            listener = nil
        }
        cable = found
        guard let found else { return report("no direct cable found, still looking") }
        if listener == nil { listen(on: found) }
    }

    private func listen(on cable: Cable) {
        let made = loopback
            ? try? NWListener(using: cable.parameters, on: Cable.loopbackPort)
            : try? NWListener(using: cable.parameters)
        guard let listener = made else { return report("cannot listen on \(cable.name), trying again") }
        self.listener = listener
        if !loopback { listener.service = NWListener.Service(type: Cable.serviceType) }
        listener.newConnectionHandler = { [weak self] in self?.accept($0, on: cable) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, self.listener === listener else { return }
            switch state {
            case .ready:
                self.report("listening on \(cable.name), port \(listener.port?.rawValue ?? 0)")
            case .waiting(let error):
                self.report("waiting to listen on \(cable.name): \(error)")
            case .failed(let error):
                self.report("listening on \(cable.name) failed: \(error)")
                listener.cancel()
                self.listener = nil
            default:
                break
            }
        }
        listener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection, on cable: Cable) {
        guard session == nil else {
            log("refused a second connection from \(connection.endpoint)")
            return connection.cancel()
        }
        let session = ReceiverSession(connection, cable: cable, queue: queue, smallWindow: smallWindow)
        self.session = session
        session.onEnd = { [weak self, weak session] in
            guard let self, self.session === session else { return }
            self.session = nil
            self.lastStatus = ""
        }
        session.start()
    }

    /// Repeats nothing, so that waiting for a cable doesn't fill the log.
    private func report(_ status: String) {
        if status != lastStatus { log(status) }
        lastStatus = status
    }
}

/// One connection, from accepting to closing.
private final class ReceiverSession {
    /// A sender may have up to 6 frames under way. Only this many are kept here before decoding, each
    /// up to 44 MB. Nothing more is read meanwhile, so the others wait in the sender.
    private static let mostWaiting = 4

    /// Called once, on `queue`.
    var onEnd: (() -> Void)?

    private let connection: NWConnection
    private let cable: Cable
    private let smallWindow: Bool

    // Only used on `queue`, the queue of the connection.
    private let queue: DispatchQueue
    private var decoder = MessageDecoder(limit: FramePacket.maxEncodedSize(
        width: PictureView.pixelWidth, height: PictureView.pixelHeight, format: .bgr24))
    private var waiting = 0
    private var isReading = false
    private var hasEnded = false
    /// The user closed the picture. Whatever still arrives is dropped.
    private var isLeaving = false
    private var timer: DispatchSourceTimer?

    // Only used on `work`, where messages are handled in order.
    private let work = DispatchQueue(label: "dev.lendlight.receiver.work", qos: .userInteractive)
    private var picture: PictureView?
    private var lastNumber: UInt32 = 0
    private var isOver = false

    // Only used on the main thread.
    private var window: PictureWindow?
    private var isClosed = false

    private struct Statistics {
        var frames = 0, tiles = 0
        var decoding = Durations(), waiting = Durations(), uploading = Durations(), presenting = Durations()
        var unreported = Durations(), repeats = 0
    }
    private let statistics = OSAllocatedUnfairLock(initialState: Statistics())

    init(_ connection: NWConnection, cable: Cable, queue: DispatchQueue, smallWindow: Bool) {
        self.connection = connection
        self.cable = cable
        self.queue = queue
        self.smallWindow = smallWindow
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard self.cable.carries(self.connection) else {
                    return self.end("it does not come over \(self.cable.name)")
                }
                log("connected: \(self.connection.endpoint)")
                self.startStatistics()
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
    }

    /// Call it on `queue`.
    func end(_ reason: String) {
        guard !hasEnded else { return }
        hasEnded = true
        log("connection closed: \(isLeaving ? "closed with Control-Option-Command-D" : reason)")
        timer?.cancel()
        connection.cancel()
        dropPicture()
        DispatchQueue.main.async { self.closeWindow() }
        onEnd?()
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
        guard !hasEnded, !isReading, isLeaving || waiting < Self.mostWaiting else { return }
        isReading = true
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.isReading = false
            guard !self.hasEnded else { return }
            do {
                if !self.isLeaving {
                    for message in try data.map({ try self.decoder.append($0) }) ?? [] { self.pass(message) }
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

    private func pass(_ message: Message) {
        waiting += 1
        work.async { [self] in
            var failure: Error?
            do { try handle(message) } catch { failure = error }
            queue.async { [self] in
                waiting -= 1
                if let failure, !isLeaving { end("bad \(message.type): \(failure)") } else { read() }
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
            guard let picture, expected.number == lastNumber else { throw WireError.malformed }
            let isEqual = picture.checksum() == expected.hash.map { String(format: "%02x", $0) }.joined()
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
        // The first frame has to fill the whole picture.
        guard packet.number > lastNumber, picture != nil || packet.isKeyframe else { throw WireError.malformed }
        let isFirst = self.picture == nil
        let picture = try self.picture ?? makePicture()
        self.picture = picture
        try picture.apply(packet)
        statistics.withLock { $0.tiles += packet.tiles.count }
        lastNumber = packet.number
        // Only now, so that bad data never covers the screen.
        if isFirst { DispatchQueue.main.async { self.openWindow(with: picture) } }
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
                case .waiting: $0.waiting.add(from: start, to: end)
                case .uploading: $0.uploading.add(from: start, to: end)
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
            guard !hasEnded, !isLeaving else { return }
            isLeaving = true
            dropPicture()
            connection.send(content: Message(type: .goodbye, payload: Data()).encoded(), completion: .idempotent)
            // Closing with unread data resets the connection, and the sender may then see only that
            // and connect again. So keep reading until the sender closes, which `read` notices.
            read()
            queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.end("") }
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
                + "waiting for the GPU \(second.waiting.text), uploading \(second.uploading.text), presenting \(second.presenting.text), "
                + "drawn again \(second.repeats) times, answer without a time \(second.unreported.text)")
        }
        timer.resume()
        self.timer = timer
    }
}

private struct NoGraphics: Error {}
