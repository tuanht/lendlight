import CableCore
import Foundation
import os

/// Sends the picture of one display over a connection, from `start` to `stop`: a keyframe, then only what changed.
/// `ColorPolicy` decides when it goes out in reduced color, which macOS then delivers itself.
///
/// Three threads work here. The capture's queue puts each frame into `inbox`, where a newer one
/// replaces it. `queue` takes the newest, encodes the tiles on all cores and keeps count of the
/// frames under way. The one of `SenderChannel` sends, and reads the confirmations.
///
/// At most 3 captured frames are held: the one in `onFrame`, the one in `inbox`, and `current`,
/// which stays for tiles that are held back until a frame is confirmed.
///
/// The frames say which size the picture has. The first one in another size starts it anew, with a keyframe.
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

    /// The receiver confirms within about 2 seconds even when its screen is off.
    private static let patience: UInt64 = 5_000_000_000
    /// How often to ask for tiles to repair, because a still screen brings no frame that would do it.
    private static let repairInterval = DispatchTimeInterval.milliseconds(50)
    /// macOS needs much less to end a capture. Whoever calls `stop` can do nothing else meanwhile.
    private static let stopPatience: TimeInterval = 3
    /// A frame goes out in parts of so many tiles, so that the cable and the receiver work on the first
    /// ones while the next ones are still compared and encoded.
    private static let partTiles = 240

    /// macOS ended the capture or didn't start it. Set it before `start`. Not called after `stop`.
    var onCaptureEnd: ((Error) -> Void)?

    /// The capture brought its first frame. Set it before `start`.
    var onFirstFrame: (() -> Void)?

    /// The numbers of the last second, once a second. Set it before `start`.
    var onSecond: ((Performance.Second) -> Void)?

    private let channel: SenderChannel
    private let capture: ScreenCapture
    private let firstSize: ShownSize
    private let options: Options
    private let isStopped = OSAllocatedUnfairLock(initialState: false)
    private let hasSample = OSAllocatedUnfairLock(initialState: false)

    private struct Inbox {
        var newest: CapturedFrame?
        /// Changed since `queue` last took a frame.
        var dirty = IndexSet()
        var replaced = 0
    }
    private let inbox = OSAllocatedUnfairLock(uncheckedState: Inbox())

    private let queue = DispatchQueue(label: "dev.lendlight.sender.stream", qos: .userInteractive)
    // Only used on `queue`.
    /// Empty until the first frame.
    private var grid = TileGrid(width: 0, height: 0)
    private var pacer: FramePacer
    private var current: CapturedFrame?
    /// The last frame before this picture or its present size. The numbers go on through the whole connection.
    private var before: UInt32
    private var lastNumber: UInt32, lastConfirmed: UInt32
    private var underWay: [(number: UInt32, tiles: Int, captured: UInt64, delivered: UInt64, sent: UInt64)] = []
    private var comparer: TileComparer
    private var statistics = Statistics()
    private var statisticsTimer: DispatchSourceTimer?

    private var policy = ColorPolicy()
    private var repairTimer: DispatchSourceTimer?
    /// Wait for the first frame in full color.
    private var toRepair = IndexSet()
    /// What `policy` wants, and what the capture was last told.
    private var wantedFormat = PixelFormat.bgr24, captureFormat = PixelFormat.bgr24
    /// What the display shows, when the capture wasn't told yet.
    private var newSize: ShownSize?
    /// True until the capture has started.
    private var isChangingCapture = true
    private var formatWantedAt: UInt64 = 0
    private var link = LinkEstimate()

    // For `verify`.
    private var isCurrentSent = false
    private var wantsChecksum = false
    private var lastChecked: UInt32

    private struct Statistics {
        var frames = 0, shown = 0, bytes = 0, tiles = 0, unchanged = 0, reduced = 0, heldBack = 0
        /// From when macOS shows the frame, and from when it delivered it, until the iMac shows it.
        var delay = Durations(), wholeDelay = Durations()
        var comparing = Durations(), encoding = Durations(), sending = Durations()
    }

    /// `size` is what the display shows now. Report others with `follow`.
    init(_ channel: SenderChannel, display: CGDirectDisplayID, size: ShownSize, options: Options) {
        self.channel = channel
        firstSize = size
        self.options = options
        before = channel.lastFrame
        lastNumber = before
        lastConfirmed = before
        lastChecked = before
        pacer = FramePacer(maxInFlight: options.inFlight)
        capture = ScreenCapture(displayID: display)
        comparer = TileComparer(grid: grid, keepsCopy: false)
    }

    func start() {
        channel.setOnAck { [weak self] number, time in
            guard let self else { return }
            self.queue.async { self.confirmed(number, at: time) }
        }
        capture.onSample = { [hasSample] _, _ in hasSample.withLock { $0 = true } }
        capture.onFrame = { [weak self] in self?.take($0) }
        capture.onStop = { [weak self] in self?.captureEnded($0) }
        Task {
            do {
                try await capture.start(drawn: firstSize.pixels, sent: StreamSize.toSend(drawn: firstSize.pixels, panel: channel.panel))
            } catch {
                return captureEnded(error)
            }
            queue.async { [self] in
                isChangingCapture = false
                changeCapture()
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.everySecond() }
        timer.resume()
        statisticsTimer = timer
    }

    /// The display shows this size now. The iMac keeps the old picture until the new one is complete.
    func follow(_ size: ShownSize) {
        queue.async { [self] in
            newSize = size
            changeCapture()
        }
    }

    /// Whether macOS has said anything about the display since `start`. It does so all the time, also when there is no frame,
    /// because the display is still for example.
    var isCaptureAlive: Bool { hasSample.withLock { $0 } }

    /// Returns when the capture has stopped, or after 3 seconds if macOS hangs. No frame goes out after that in either case.
    /// Call it once, and not on the main thread.
    func stop() {
        isStopped.withLock { $0 = true }
        channel.setOnAck(nil)
        statisticsTimer?.cancel()
        let stopped = DispatchSemaphore(value: 0), start = Self.seconds
        Task {
            await capture.stop()
            stopped.signal()
            let time = Self.seconds - start
            if time >= Self.stopPatience { log(String(format: "the capture that hung ended after %.0f seconds", time)) }
        }
        if stopped.wait(timeout: .now() + Self.stopPatience) == .timedOut {
            log("macOS has not ended the capture after 3 seconds, so the next one may run beside it")
        }
        queue.sync {
            current = nil
            repairTimer?.cancel()
        }
        inbox.withLock { $0 = Inbox() }
    }

    private var hasEnded: Bool { isStopped.withLock { $0 } || channel.hasEnded }

    private func captureEnded(_ error: Error) {
        if !isStopped.withLock({ $0 }) { onCaptureEnd?(error) }
    }

    // MARK: Capture

    private func take(_ frame: CapturedFrame) {
        let grid = TileGrid(width: frame.size.width, height: frame.size.height)
        let dirty = options.wholeFrames ? IndexSet(integersIn: 0 ..< grid.count) : grid.tiles(touching: frame.dirty)
        let isWaiting = inbox.withLockUnchecked { inbox in
            // In another size, the numbers of the tiles mean other places.
            if inbox.newest?.size != frame.size { inbox.dirty = [] }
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
        if current == nil { onFirstFrame?() }
        if newest.size != current?.size { startPicture(newest.size) }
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

    /// The next frame is a keyframe.
    private func startPicture(_ size: PixelSize) {
        if current != nil { log("the picture has \(size.width) x \(size.height) pixels now") }
        grid = TileGrid(width: size.width, height: size.height)
        comparer = TileComparer(grid: grid, keepsCopy: options.verify || options.wholeFrames)
        pacer.reset(all: IndexSet(integersIn: 0 ..< grid.count))
        policy.startPicture()
        toRepair = []
        // Their confirmations don't count any more.
        underWay = []
        before = lastNumber
    }

    private func sendNewest() {
        guard !hasEnded, let dirty = takeNewest() else { return }
        let tiles = pacer.offer(dirty: dirty)
        judge(isHeld: tiles == nil && !dirty.isEmpty, changed: tiles.map(send) ?? 0)
    }

    /// Call it for each captured frame that `queue` took.
    private func judge(isHeld: Bool, changed: Int) {
        // Until the first confirmation, the receiver is still opening its window, which says nothing about the link.
        let isBusy = isHeld && lastConfirmed > before
        if isBusy {
            statistics.heldBack += 1
            link.frameHeld(at: Self.seconds)
        } else {
            link.framePassed()
        }
        follow(policy.frameArrived(linkBusy: isBusy, fitsFullColor: link.fitsFullColor(tiles: changed), at: Self.seconds))
    }

    private func confirmed(_ number: UInt32, at time: UInt64) {
        // Older ones belong to the picture before this one.
        guard !hasEnded, number > before else { return }
        statistics.shown += 1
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
            link.confirmed(tiles: frame.tiles)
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
            channel.lastFrame = number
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

    /// The first frame of a picture has to be a keyframe, and for it every tile counts as changed.
    private func payload(of frame: CapturedFrame, number: UInt32, tiles: IndexSet, continues: Bool) -> Data {
        frame.withPixels { pixels in
            guard case .bgra(let bgra, let stride) = pixels else {
                return FramePacket.encodedRaw(number: number, captureNanos: frame.captureNanos, grid: grid,
                                              isKeyframe: number == before + 1, continues: continues, pixels: pixels, tiles: tiles)
            }
            return FramePacket(number: number, captureNanos: frame.captureNanos, width: grid.width, height: grid.height,
                               format: .bgr24, isKeyframe: number == before + 1, continues: continues,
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
        channel.transmit(Message(type: .status, payload: PictureChecksum(number: lastNumber, hash: comparer.hash(current: current)).encoded()))
    }

    // MARK: Color, on `queue`

    /// The clock of `policy`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func follow(_ format: PixelFormat) {
        if format != wantedFormat {
            if format == .nv12 { link.switchedToReduced(at: Self.seconds) }
            wantedFormat = format
            formatWantedAt = DispatchTime.now().uptimeNanoseconds
            log("switching to \(format)" + (format == .nv12 ? String(format: ", the link carries about %.0f MB/s of full color", link.bytesPerSecond / 1e6) : ""))
            changeCapture()
        }
        watchForQuiet()
    }

    /// One change of the capture at a time, so that the last one wins. The size goes first, because the picture waits for it.
    private func changeCapture() {
        guard !isChangingCapture, newSize != nil || wantedFormat != captureFormat else { return }
        isChangingCapture = true
        let size = newSize, format = size == nil ? wantedFormat : captureFormat
        newSize = nil
        Task {
            do {
                if let size {
                    try await capture.setSize(drawn: size.pixels, sent: StreamSize.toSend(drawn: size.pixels, panel: channel.panel))
                } else {
                    try await capture.setFormat(format)
                }
            } catch ScreenCapture.Failure.stopped {
                // `onCaptureEnd` says why, for example that the user stopped it.
            } catch {
                // The same can be the reason here, and macOS reports it separately, perhaps a little later.
                try? await Task.sleep(for: .seconds(1))
                if !hasEnded { captureEnded(error) }
            }
            queue.async { [self] in
                isChangingCapture = false
                captureFormat = format
                changeCapture()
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
        guard !hasEnded else { return }
        let second = statistics
        statistics = Statistics()
        log(String(format: "%d fps, %d shown, %d of them nv12, %.0f Mbit/s, %d tiles per frame, %d held back, %d tiles unchanged; median / highest: "
                       + "delay %@, since delivery %@, comparing %@, encoding %@, sending %@",
                   second.frames, second.shown, second.reduced, Double(second.bytes) * 8 / 1e6,
                   second.frames == 0 ? 0 : second.tiles / second.frames, second.heldBack, second.unchanged,
                   second.delay.text, second.wholeDelay.text, second.comparing.text, second.encoding.text, second.sending.text))
        onSecond?(Performance.Second(delay: second.delay.seconds(share: 0.5), shown: second.shown, bytes: second.bytes))
        if options.verify, lastChecked != lastNumber {
            // With changes held back, it has to wait until they are sent.
            wantsChecksum = true
            if isCurrentSent { sendChecksum() }
        }
        if let oldest = underWay.first, DispatchTime.now().uptimeNanoseconds - oldest.sent > Self.patience {
            channel.end("no confirmation for 5 seconds")
        }
    }

    /// Returns the number of bytes. `isLast` ends a frame, for the statistics.
    private func transmit(_ message: Message, isLast: Bool) -> Int {
        guard isLast else { return channel.transmit(message) }
        let handedOver = DispatchTime.now().uptimeNanoseconds
        return channel.transmit(message) { [weak self] now in
            guard let self else { return }
            self.queue.async { self.statistics.sending.add(from: handedOver, to: now) }
        }
    }
}
