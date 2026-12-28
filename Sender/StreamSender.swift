import CableCore
import Foundation
import Network
import os

/// Sends the picture of one display over one connection: a keyframe, then only what changed.
///
/// Three threads work here. The capture's queue puts each frame into `inbox`, where a newer one
/// replaces it. `queue` takes the newest, encodes the tiles on all cores and keeps count of the
/// frames under way. `network` sends, and reads the confirmations.
///
/// At most 3 captured frames are held: the one in `onFrame`, the one in `inbox`, and `current`,
/// which stays for tiles that are held back until a frame is confirmed.
final class StreamSender {
    struct Options {
        /// Sends every tile of each frame, to measure the most the cable and the Macs can do.
        var wholeFrames = false
        /// Sends a checksum of the whole picture once a second.
        var verify = false
        /// How many frames may be under way, that is, sent and not yet shown. More let the steps on
        /// both Macs overlap better, but only up to a point, and then they only add delay.
        var inFlight = 3
    }

    enum End {
        case lost(String)
        /// The other side doesn't want to be connected again.
        case goodbye
        case stopped
    }

    /// The receiver confirms within about 2 seconds even when its screen is off.
    private static let patience: UInt64 = 5_000_000_000
    /// Small parts, few at a time: with a whole frame queued, Network.framework may write it to the
    /// end before it reads the confirmation that has arrived meanwhile.
    private static let partSize = 1 << 20
    private static let mostParts = 2

    private let connection: NWConnection
    private let capture: ScreenCapture
    private let options: Options
    private let ended = DispatchSemaphore(value: 0)
    private let end = OSAllocatedUnfairLock<End?>(initialState: nil)

    private struct Inbox {
        var newest: CapturedFrame?
        /// Changed since `queue` last took a frame.
        var dirty = IndexSet()
        var replaced = 0
    }
    private let inbox = OSAllocatedUnfairLock(uncheckedState: Inbox())

    private let queue = DispatchQueue(label: "dev.lendlight.sender.stream", qos: .userInteractive)
    // Only used on `queue`.
    private let grid = TileGrid(width: DisplaySizes.standard.pixelWidth, height: DisplaySizes.standard.pixelHeight)
    private var pacer: FramePacer
    private var current: CapturedFrame?
    private var lastNumber: UInt32 = 0
    private var underWay: [(number: UInt32, captured: UInt64, sent: UInt64)] = []
    private var lastChecksum: UInt64 = 0
    private var statistics = Statistics()

    private struct Statistics {
        var frames = 0, bytes = 0, tiles = 0, keyframes = 0, heldBack = 0
        var encoding = Durations(), delay = Durations()
    }

    private let network = DispatchQueue(label: "dev.lendlight.sender.network", qos: .userInteractive)
    // Only used on `network`.
    private var decoder = MessageDecoder(limit: 4096)
    private var unsent: [Data] = []
    private var partsUnderWay = 0

    /// `connection` is ready.
    init(_ connection: NWConnection, display: CGDirectDisplayID, options: Options) {
        self.connection = connection
        self.options = options
        pacer = FramePacer(maxInFlight: options.inFlight)
        capture = ScreenCapture(displayID: display)
    }

    /// Returns when the connection has ended and the capture has stopped. Not for the main thread.
    func run() -> End {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let error), .failed(let error): self?.finish(.lost("\(error)"))
            default: break
            }
        }
        // False when the cable is pulled.
        connection.viabilityUpdateHandler = { [weak self] in
            if !$0 { self?.finish(.lost("the cable is gone")) }
        }
        network.async { self.read() }

        queue.sync { pacer.reset(all: IndexSet(integersIn: 0 ..< grid.count)) }
        capture.onFrame = { [weak self] in self?.take($0) }
        capture.onStop = { [weak self] in self?.finish(.lost("macOS ended the capture: \($0)")) }
        Task {
            do { try await capture.start() } catch { finish(.lost("the capture did not start: \(error)")) }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.everySecond() }
        timer.resume()

        ended.wait()
        timer.cancel()
        let stopped = DispatchSemaphore(value: 0)
        Task {
            await capture.stop()
            stopped.signal()
        }
        stopped.wait()
        connection.cancel()
        queue.sync { current = nil }
        inbox.withLock { $0 = Inbox() }
        return end.withLock { $0 } ?? .stopped
    }

    /// Only the first call counts.
    func finish(_ reason: End) {
        let isFirst = end.withLock { end in
            guard end == nil else { return false }
            end = reason
            return true
        }
        if isFirst { ended.signal() }
    }

    private var hasEnded: Bool { end.withLock { $0 != nil } }

    // MARK: Capture

    private func take(_ frame: CapturedFrame) {
        let dirty = options.wholeFrames ? IndexSet(integersIn: 0 ..< grid.count) : grid.tiles(touching: frame.dirty)
        let isWaiting = inbox.withLockUnchecked { inbox in
            defer {
                inbox.newest = frame
                inbox.dirty.formUnion(dirty)
            }
            if inbox.newest != nil { inbox.replaced += 1 }
            return inbox.newest != nil
        }
        // Otherwise `queue` was already asked to come, and will find this frame.
        if !isWaiting { queue.async { self.sendNewest() } }
    }

    // MARK: Encoding, on `queue`

    /// Makes the newest captured frame the current one. Returns what changed since the one before.
    private func takeNewest() -> IndexSet {
        inbox.withLockUnchecked { inbox in
            guard let newest = inbox.newest else { return [] }
            current = newest
            statistics.heldBack += inbox.replaced
            defer { inbox = Inbox() }
            return inbox.dirty
        }
    }

    private func sendNewest() {
        guard !hasEnded else { return }
        let dirty = takeNewest()
        if let tiles = pacer.offer(dirty: dirty) {
            send(tiles)
        } else if !dirty.isEmpty {
            statistics.heldBack += 1
        }
    }

    private func confirmed(_ number: UInt32, at time: UInt64) {
        guard !hasEnded else { return }
        guard number <= lastNumber else { return finish(.lost("it confirmed a frame that was never sent")) }
        // The held-back tiles are read from `current`, so make that the newest frame first.
        if let tiles = pacer.offer(dirty: takeNewest()) { send(tiles) }
        while let frame = underWay.first, frame.number <= number {
            underWay.removeFirst()
            statistics.delay.add(from: frame.captured, to: time)
            if let tiles = pacer.acknowledged() { send(tiles) }
        }
    }

    private func send(_ tiles: IndexSet) {
        guard let frame = current else { return }
        let surface = frame.surface
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let pixels = UnsafeRawPointer(IOSurfaceGetBaseAddress(surface)), stride = IOSurfaceGetBytesPerRow(surface)

        let start = DispatchTime.now().uptimeNanoseconds
        lastNumber += 1
        let isKeyframe = tiles.count == grid.count
        let packet = FramePacket(number: lastNumber, captureNanos: frame.captureNanos,
                                 width: grid.width, height: grid.height, format: .bgr24, isKeyframe: isKeyframe,
                                 tiles: encode(tiles, of: pixels, stride: stride))
        let size = transmit(Message(type: .frame, payload: packet.encoded()))
        let now = DispatchTime.now().uptimeNanoseconds
        statistics.encoding.add(from: start, to: now)
        underWay.append((lastNumber, frame.captureNanos, now))
        statistics.frames += 1
        statistics.bytes += size
        statistics.tiles += tiles.count
        statistics.keyframes += isKeyframe ? 1 : 0

        // Every change up to `current` has been sent now, so the receiver should have exactly its picture.
        if options.verify, now - lastChecksum >= 1_000_000_000 {
            lastChecksum = now
            let hash = PictureChecksum.hash(bgra: pixels, stride: stride, width: grid.width, height: grid.height)
            transmit(Message(type: .status, payload: PictureChecksum(number: lastNumber, hash: hash).encoded()))
        }
    }

    private func encode(_ tiles: IndexSet, of pixels: UnsafeRawPointer, stride: Int) -> [EncodedTile] {
        let indexes = Array(tiles)
        return [EncodedTile](unsafeUninitializedCapacity: indexes.count) { buffer, count in
            // Each thread writes only its own places.
            nonisolated(unsafe) let places = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: indexes.count) { i in
                let tile = TileCodec.encode(bgra: pixels, stride: stride, rect: grid.rect(indexes[i]), index: indexes[i])
                (places + i).initialize(to: tile)
            }
            count = indexes.count
        }
    }

    private func everySecond() {
        let second = statistics
        statistics = Statistics()
        log(String(format: "%d fps, %.1f Mbit/s, median / highest: delay %@, encoding %@; %d tiles per frame, %d keyframes, %d held back",
                   second.frames, Double(second.bytes) * 8 / 1e6, second.delay.text, second.encoding.text,
                   second.frames == 0 ? 0 : second.tiles / second.frames, second.keyframes, second.heldBack))
        if let oldest = underWay.first, DispatchTime.now().uptimeNanoseconds - oldest.sent > Self.patience {
            finish(.lost("no confirmation for 5 seconds"))
        }
    }

    // MARK: Network

    /// Returns the number of bytes.
    @discardableResult
    private func transmit(_ message: Message) -> Int {
        let header = message.encodedHeader, payload = message.payload
        network.async { [self] in
            unsent.append(header)
            for start in Swift.stride(from: payload.startIndex, to: payload.endIndex, by: Self.partSize) {
                unsent.append(payload[start ..< min(start + Self.partSize, payload.endIndex)])
            }
            sendParts()
        }
        return header.count + payload.count
    }

    private func sendParts() {
        while !unsent.isEmpty, partsUnderWay < Self.mostParts {
            partsUnderWay += 1
            connection.send(content: unsent.removeFirst(), completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error { return self.finish(.lost("\(error)")) }
                self.network.async {
                    self.partsUnderWay -= 1
                    self.sendParts()
                }
            })
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            let time = DispatchTime.now().uptimeNanoseconds
            guard let self, !self.hasEnded else { return }
            self.network.async {
                do {
                    for message in try data.map({ try self.decoder.append($0) }) ?? [] { try self.handle(message, at: time) }
                } catch {
                    return self.finish(.lost("bad data: \(error)"))
                }
                // Network.framework can report "Network is down" when the other side only closed.
                if let error { return self.finish(.lost("\(error)")) }
                if isComplete { return self.finish(.lost("the receiver closed it")) }
                self.read()
            }
        }
    }

    private func handle(_ message: Message, at time: UInt64) throws {
        switch message.type {
        case .ack:
            let number = try message.acknowledgedFrame()
            queue.async { self.confirmed(number, at: time) }
        case .goodbye:
            finish(.goodbye)
        case .heartbeat, .status:
            break
        default:
            throw WireError.malformed
        }
    }
}
