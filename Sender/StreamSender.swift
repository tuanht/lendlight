import CableCore
import Foundation
import Network
import os

/// Sends the picture of one display over one connection: a keyframe, then only what changed.
/// `ColorPolicy` decides when it goes out in reduced color, which macOS then delivers itself.
///
/// Three threads work here. The capture's queue puts each frame into `inbox`, where a newer one
/// replaces it. `queue` takes the newest, encodes the tiles on all cores and keeps count of the
/// frames under way. `network` sends, and reads the confirmations.
///
/// At most 3 captured frames are held: the one in `onFrame`, the one in `inbox`, and `current`,
/// which stays for tiles that are held back until a frame is confirmed.
final class StreamSender: @unchecked Sendable {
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
    /// How often to ask for tiles to repair, because a still screen brings no frame that would do it.
    private static let repairInterval = DispatchTimeInterval.milliseconds(50)
    /// A frame goes out in parts of so many tiles, so that the cable and the receiver work on the first
    /// ones while the next ones are still compared and encoded.
    private static let partTiles = 240
    /// What a tile takes in full color at most.
    private static let fullColorTile = 12_288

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
    private var lastNumber: UInt32 = 0, lastConfirmed: UInt32 = 0
    private var underWay: [(number: UInt32, tiles: Int, captured: UInt64, delivered: UInt64, sent: UInt64)] = []
    private var comparer: TileComparer
    private var statistics = Statistics()

    private var policy = ColorPolicy()
    private var repairTimer: DispatchSourceTimer?
    /// Wait for the first frame in full color.
    private var toRepair = IndexSet()
    /// What `policy` wants, and what the capture was last told.
    private var wantedFormat = PixelFormat.bgr24, captureFormat = PixelFormat.bgr24
    private var isChangingFormat = false
    private var formatWantedAt: UInt64 = 0
    /// The tiles confirmed since frames began to be held back. They show what the link can do.
    private var busy: (since: UInt64, confirmedTiles: Int)?
    /// In bytes of full color per second, from the last time that frames were held back before a switch.
    /// Starts with the 10 Gbit/s of the slowest Thunderbolt network.
    private var linkSpeed = 1.25e9

    // For `verify`.
    private var isCurrentSent = false
    private var wantsChecksum = false
    private var lastChecked: UInt32 = 0

    private struct Statistics {
        var frames = 0, bytes = 0, tiles = 0, unchanged = 0, reduced = 0, heldBack = 0
        /// From when macOS shows the frame, and from when it delivered it, until the iMac shows it.
        var delay = Durations(), wholeDelay = Durations()
        var comparing = Durations(), encoding = Durations(), sending = Durations()
    }

    private let network = DispatchQueue(label: "dev.lendlight.sender.network", qos: .userInteractive)
    // Only used on `network`.
    private var decoder = MessageDecoder(limit: 4096)
    /// The last part of a message has the time when the message was handed over.
    private var unsent: [(part: Data, since: UInt64?)] = []
    private var partsUnderWay = 0

    /// `connection` is ready.
    init(_ connection: NWConnection, display: CGDirectDisplayID, options: Options) {
        self.connection = connection
        self.options = options
        pacer = FramePacer(maxInFlight: options.inFlight)
        capture = ScreenCapture(displayID: display)
        comparer = TileComparer(grid: grid, keepsCopy: options.verify || options.wholeFrames)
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
        queue.sync {
            current = nil
            repairTimer?.cancel()
        }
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

    /// Makes the newest captured frame the current one. Returns what changed since the one before,
    /// or nil when there is no new frame.
    private func takeNewest() -> IndexSet? {
        let taken = inbox.withLockUnchecked { inbox in
            defer { inbox = Inbox() }
            return inbox
        }
        guard let newest = taken.newest else { return nil }
        if let current, current.format != newest.format {
            let wait = Double(DispatchTime.now().uptimeNanoseconds - formatWantedAt) / 1e6
            log(String(format: "the first frame in \(newest.format) came after %.0f ms", wait))
        }
        current = newest
        statistics.heldBack += taken.replaced
        var dirty = taken.dirty
        if newest.format == .bgr24 {
            dirty.formUnion(toRepair)
            toRepair = []
        }
        if !dirty.isEmpty { isCurrentSent = false }
        return dirty
    }

    private func sendNewest() {
        guard !hasEnded, let dirty = takeNewest() else { return }
        let tiles = pacer.offer(dirty: dirty)
        judge(isHeld: tiles == nil && !dirty.isEmpty, changed: tiles.map(send) ?? 0)
    }

    /// Call it for each captured frame that `queue` took.
    private func judge(isHeld: Bool, changed: Int) {
        // Until the first confirmation, the receiver is still opening its window, which says nothing about the link.
        let isBusy = isHeld && lastConfirmed > 0
        if isBusy {
            statistics.heldBack += 1
            busy = busy ?? (DispatchTime.now().uptimeNanoseconds, 0)
        } else {
            busy = nil
        }
        let fits = Double(changed * Self.fullColorTile * 60) <= 0.8 * linkSpeed
        follow(policy.frameArrived(linkBusy: isBusy, fitsFullColor: fits, at: Self.seconds))
    }

    private func confirmed(_ number: UInt32, at time: UInt64) {
        guard number <= lastNumber else { return finish(.lost("it confirmed a frame that was never sent")) }
        guard !hasEnded else { return }
        // The held-back tiles are read from `current`, so make that the newest frame first.
        let dirty = takeNewest()
        // Without room, this only adds them to the held-back tiles, and the confirmation sends them all.
        let tiles = dirty.flatMap { pacer.offer(dirty: $0) }
        var isHeld = tiles == nil && dirty?.isEmpty == false, changed = tiles.map(send) ?? 0
        lastConfirmed = max(lastConfirmed, number)
        while let frame = underWay.first, frame.number <= number {
            underWay.removeFirst()
            statistics.delay.add(from: frame.captured, to: time)
            statistics.wholeDelay.add(from: frame.delivered, to: time)
            busy?.confirmedTiles += frame.tiles
            if let tiles = pacer.acknowledged() {
                isHeld = false
                changed += send(tiles)
            }
        }
        // Only now, because a frame that got the place just freed did not have to wait for the link.
        if dirty != nil { judge(isHeld: isHeld, changed: changed) }
    }

    /// Sends those of the tiles that really changed, and returns their number.
    @discardableResult
    private func send(_ tiles: IndexSet) -> Int {
        guard let frame = current else { return 0 }
        let start = DispatchTime.now().uptimeNanoseconds
        let number = lastNumber + 1, compared = comparer.tilesToCompare(of: tiles)
        var candidates = Array(tiles), changed = IndexSet(), size = 0, comparing: UInt64 = 0
        // A sample is compared at once for the whole frame, because it takes less time than going part by part.
        let isSample = compared.count < tiles.count
        if isSample {
            candidates = Array(comparer.changed(in: frame, candidates: tiles, comparing: compared))
            comparing = DispatchTime.now().uptimeNanoseconds - start
        }
        for first in Swift.stride(from: 0, to: candidates.count, by: Self.partTiles) {
            let end = min(first + Self.partTiles, candidates.count), isLast = end == candidates.count
            let part = IndexSet(candidates[first ..< end])
            let compareStart = DispatchTime.now().uptimeNanoseconds
            var changedPart = isSample ? part : comparer.changed(in: frame, candidates: part, comparing: part)
            if options.wholeFrames { changedPart = part }
            comparing += DispatchTime.now().uptimeNanoseconds - compareStart
            changed.formUnion(changedPart)
            // The last part ends the frame, so it goes out even when it is empty, unless nothing went before it.
            guard !changedPart.isEmpty || isLast && !changed.isEmpty else { continue }
            size += transmit(Message(type: .frame, payload: payload(
                of: frame, number: number, tiles: changedPart, continues: !isLast)), isLast: isLast)
        }
        comparer.finished(candidates: tiles, compared: compared, changed: changed)
        let now = DispatchTime.now().uptimeNanoseconds
        statistics.comparing.add(from: 0, to: comparing)
        statistics.encoding.add(from: start + comparing, to: now)
        statistics.unchanged += tiles.count - changed.count
        // Every change up to `current` is on its way now.
        isCurrentSent = true
        defer { if wantsChecksum { sendChecksum() } }
        guard !changed.isEmpty else {
            // Nothing went out, so nothing will be confirmed.
            _ = pacer.acknowledged()
            return 0
        }
        lastNumber = number
        underWay.append((number, changed.count, frame.captureNanos, frame.deliveredNanos, now))
        statistics.frames += 1
        statistics.bytes += size
        statistics.tiles += changed.count
        if frame.format == .nv12 {
            statistics.reduced += 1
            policy.sentReduced(changed)
            watchForQuiet()
        }
        return changed.count
    }

    /// The first frame of a connection has to be a keyframe, and for it every tile counts as changed.
    private func payload(of frame: CapturedFrame, number: UInt32, tiles: IndexSet, continues: Bool) -> Data {
        frame.withPixels { pixels in
            guard case .bgra(let bgra, let stride) = pixels else {
                return FramePacket.encodedRaw(number: number, captureNanos: frame.captureNanos, grid: grid,
                                              isKeyframe: number == 1, continues: continues, pixels: pixels, tiles: tiles)
            }
            return FramePacket(number: number, captureNanos: frame.captureNanos, width: grid.width, height: grid.height,
                               format: .bgr24, isKeyframe: number == 1, continues: continues,
                               tiles: encode(tiles, of: bgra, stride: stride)).encoded()
        }
    }

    private func encode(_ tiles: IndexSet, of pixels: UnsafeRawPointer, stride: Int) -> [EncodedTile] {
        let indexes = Array(tiles)
        return [EncodedTile](unsafeUninitializedCapacity: indexes.count) { buffer, count in
            // Each thread writes only its own places.
            nonisolated(unsafe) let places = buffer.baseAddress!
            nonisolated(unsafe) let pixels = pixels
            forEachInParallel(indexes.count, atATime: 8) { i in
                let tile = TileCodec.encode(bgra: pixels, stride: stride, rect: grid.rect(indexes[i]), index: indexes[i])
                (places + i).initialize(to: tile)
            }
            count = indexes.count
        }
    }

    private func sendChecksum() {
        wantsChecksum = false
        guard let current, lastChecked != lastNumber else { return }
        lastChecked = lastNumber
        transmit(Message(type: .status, payload: PictureChecksum(number: lastNumber, hash: comparer.hash(current: current)).encoded()))
    }

    // MARK: Color, on `queue`

    /// The clock of `policy`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func follow(_ format: PixelFormat) {
        if format != wantedFormat {
            if format == .nv12 { measureLink() }
            wantedFormat = format
            formatWantedAt = DispatchTime.now().uptimeNanoseconds
            log("switching to \(format)" + (format == .nv12 ? String(format: ", the link carried %.0f MB/s of full color", linkSpeed / 1e6) : ""))
            changeFormat()
        }
        watchForQuiet()
    }

    /// Counts each tile with its full size, as `fitsFullColor` does, also when it was sent compressed.
    ///
    /// Frames are also held back when only the receiver was held up for a moment, and that would look like
    /// a very slow link. So the speed falls by half at most. A link that is slower gets there in a few steps.
    private func measureLink() {
        guard let busy else { return }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - busy.since) / 1e9
        linkSpeed = max(Double(busy.confirmedTiles * Self.fullColorTile) / seconds, linkSpeed / 2)
    }

    /// One change at a time, so that the last one wins.
    private func changeFormat() {
        guard !isChangingFormat, wantedFormat != captureFormat else { return }
        isChangingFormat = true
        let format = wantedFormat
        Task {
            do { try await capture.setFormat(format) } catch { finish(.lost("macOS did not change the format: \(error)")) }
            queue.async { [self] in
                isChangingFormat = false
                captureFormat = format
                changeFormat()
            }
        }
    }

    /// Runs the timer only while there is something to repair, so that a still picture costs nothing.
    private func watchForQuiet() {
        guard policy.isWaitingForQuiet else {
            repairTimer?.cancel()
            repairTimer = nil
            return
        }
        guard repairTimer == nil, !hasEnded else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.repairInterval, repeating: Self.repairInterval, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.repair() }
        timer.resume()
        repairTimer = timer
    }

    private func repair() {
        guard !hasEnded else { return }
        if let tiles = policy.tilesToRepair(at: Self.seconds) {
            toRepair.formUnion(tiles)
            follow(.bgr24)
            // Full color may be back already, and then no other frame has to come.
            if current?.format == .bgr24 {
                defer { toRepair = [] }
                if let tiles = pacer.offer(dirty: toRepair) { send(tiles) }
            }
        } else {
            watchForQuiet()
        }
    }

    // MARK: Once a second, on `queue`

    private func everySecond() {
        let second = statistics
        statistics = Statistics()
        log(String(format: "%d fps, %d of them nv12, %.0f Mbit/s, %d tiles per frame, %d held back, %d tiles unchanged; median / highest: "
                       + "delay %@, since delivery %@, comparing %@, encoding %@, sending %@",
                   second.frames, second.reduced, Double(second.bytes) * 8 / 1e6,
                   second.frames == 0 ? 0 : second.tiles / second.frames, second.heldBack, second.unchanged,
                   second.delay.text, second.wholeDelay.text, second.comparing.text, second.encoding.text, second.sending.text))
        if options.verify, lastChecked != lastNumber {
            // With changes held back, it has to wait until they are sent.
            wantsChecksum = true
            if isCurrentSent { sendChecksum() }
        }
        if let oldest = underWay.first, DispatchTime.now().uptimeNanoseconds - oldest.sent > Self.patience {
            finish(.lost("no confirmation for 5 seconds"))
        }
    }

    // MARK: Network

    /// Returns the number of bytes. `isLast` ends a frame, for the statistics.
    @discardableResult
    private func transmit(_ message: Message, isLast: Bool = false) -> Int {
        let header = message.encodedHeader, payload = message.payload
        let handedOver = DispatchTime.now().uptimeNanoseconds
        network.async { [self] in
            unsent.append((header, nil))
            for start in Swift.stride(from: payload.startIndex, to: payload.endIndex, by: Self.partSize) {
                unsent.append((payload[start ..< min(start + Self.partSize, payload.endIndex)], nil))
            }
            if isLast { unsent[unsent.count - 1].since = handedOver }
            sendParts()
        }
        return header.count + payload.count
    }

    private func sendParts() {
        while !unsent.isEmpty, partsUnderWay < Self.mostParts {
            partsUnderWay += 1
            let (part, since) = unsent.removeFirst()
            connection.send(content: part, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error { return self.finish(.lost("\(error)")) }
                if let since {
                    let now = DispatchTime.now().uptimeNanoseconds
                    self.queue.async { self.statistics.sending.add(from: since, to: now) }
                }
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
