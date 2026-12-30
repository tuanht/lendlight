import AppKit
import CableCore
import os
import ScreenCaptureKit

/// The virtual display and the capture of it. Carries out what `ConnectionPolicy` wants for them, one after the other,
/// on a queue of its own, because the virtual display makes its caller wait.
final class SenderPicture: @unchecked Sendable {
    enum Problem {
        /// The user stopped the capture in the menu bar controls of macOS.
        case stoppedByUser
        case failed
    }

    /// macOS remembers the place of the screen by it. Later each iMac gets its own.
    private static let serial: UInt32 = 1
    private static let sizesKey = "displaySizes"
    /// By then, `watcher` has long given in to whatever size macOS shows.
    private static let sizePatience: TimeInterval = 8
    /// How long macOS may say nothing at all after the start of a capture.
    private static let capturePatience: TimeInterval = 8

    /// The picture ended by itself, and the iMac shows its own desktop. Set it before the first call.
    var onProblem: ((Problem) -> Void)?
    /// The numbers of each second of the picture on this connection, and nil when it ends. Called on a queue of its own.
    /// Set it before the first call.
    var onSecond: ((SenderChannel, Performance.Second?) -> Void)?

    private let options: StreamSender.Options
    private let showsPattern: Bool
    private let settings: UserDefaults?
    private let queue = DispatchQueue(label: "dev.lendlight.sender.picture", qos: .userInitiated)

    // Only used on `queue`.
    private var display: VirtualDisplay?
    private var sizes: SavedSizes
    /// Follows the size of `display`, on behalf of the iMac with the key `sizeOwner`.
    private var watcher: DisplaySizeWatcher?
    /// Nil when the user forgot that iMac meanwhile, so that nothing is saved for it any more.
    private var sizeOwner: Data?
    /// What to capture. Nil until `watcher` has said so, also after a sleep.
    private var size: ShownSize?
    private var pattern: (window: PatternWindow, size: ShownSize)?
    /// The connection that has the picture, or gets none.
    private var channel: SenderChannel?
    private var stream: StreamSender?
    /// The next stream starts as soon as there is a `size`.
    private var isWaitingForSize = false
    /// What `channel` was told. There is no `stream` while the display sleeps, although the picture is on.
    private var news = PictureNews()
    private var patience = PicturePatience()
    /// Another try, another look at a failure, or the look whether the capture of `stream` has begun.
    private var retry: DispatchWorkItem?
    /// Logged since the last start, sleep or wake. A try can fail many times.
    private var reported: Set<String> = []
    private var removal: DispatchWorkItem?

    /// `settings` keeps the display sizes. Nil forgets them, for tests.
    init(_ options: StreamSender.Options, showsPattern: Bool, settings: UserDefaults?) {
        self.options = options
        self.showsPattern = showsPattern
        self.settings = settings
        sizes = SavedSizes(stored: settings?.object(forKey: Self.sizesKey))
    }

    /// Shows the picture on the iMac, which hears of `screen` before. Only that when the picture is already there.
    func show(on channel: SenderChannel, screen: ScreenStatus) {
        queue.async { [self] in
            guard !channel.hasEnded else { return }
            use(channel)
            send(news.report(screen))
            guard !news.isOn else { return }
            endStream()
            keepDisplay()
            reported = []
            patience.started()
            start(on: channel)
        }
    }

    /// Tells the iMac, once it knows whether there is a picture.
    func report(_ screen: ScreenStatus) {
        queue.async { [self] in
            send(news.report(screen))
        }
    }

    /// The connection and the virtual display stay.
    func displaySlept() {
        queue.async { [self] in
            patience.slept()
            watcher?.slept()
            size = nil
            reported = []
            endStream()
        }
    }

    /// The picture starts again, with a keyframe.
    func displayWoke() {
        queue.async { [self] in
            patience.woke(at: Self.seconds)
            watcher?.woke()
            reported = []
            guard news.isOn, stream == nil, let channel, !channel.hasEnded else { return }
            start(on: channel)
        }
    }

    /// The iMac with this key starts with the standard size again.
    func forgetSize(for publicKey: Data) {
        queue.async { [self] in
            if sizeOwner == publicKey { sizeOwner = nil }
            save(nil, for: publicKey)
        }
    }

    /// Lets the iMac show its own desktop.
    func showNothing(on channel: SenderChannel) {
        queue.async { self.hide(on: channel) }
    }

    /// The connection is over. The display stays until `removeDisplay`.
    func connectionEnded() {
        queue.async { [self] in
            endStream()
            channel = nil
            news.startConnection()
        }
    }

    func removeDisplay(after time: TimeInterval) {
        queue.async { [self] in
            keepDisplay()
            guard time > 0 else { return removeDisplay() }
            let removal = DispatchWorkItem { [weak self] in
                guard let self, self.display != nil else { return }
                log(String(format: "no connection for %.0f seconds", time))
                self.removeDisplay()
            }
            self.removal = removal
            queue.asyncAfter(deadline: .now() + time, execute: removal)
        }
    }

    /// Calls off a removal that waits for its time.
    func keepDisplayForNow() {
        queue.async { self.keepDisplay() }
    }

    /// Calls `done` when the virtual display is gone.
    func end(done: @escaping () -> Void) {
        queue.async { [self] in
            keepDisplay()
            removeDisplay()
            done()
        }
    }

    // MARK: On `queue`

    private func keepDisplay() {
        removal?.cancel()
        removal = nil
    }

    private func hide(on channel: SenderChannel) {
        use(channel)
        guard news.isOn || !news.hasMode else { return cancelRetry() }
        endStream()
        send(news.use(.idle))
    }

    /// `news` is about this connection from now on.
    private func use(_ channel: SenderChannel) {
        guard self.channel !== channel else { return }
        endStream()
        self.channel = channel
        news.startConnection()
    }

    private func send(_ messages: [Message]) {
        for message in messages { channel?.transmit(message) }
    }

    /// Repeats nothing, so that many tries don't fill the log.
    private func report(_ status: String) {
        if reported.insert(status).inserted { log(status) }
    }

    /// The clock of `patience`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func start(on channel: SenderChannel) {
        // macOS creates and captures no display then.
        guard !patience.isAsleep else { return send(news.use(.display)) }
        guard prepareDisplay(for: channel.iMac.publicKey) else { return failed(on: channel) }
        // Creating the display takes a while.
        guard !channel.hasEnded else { return }
        send(news.use(.display))
        isWaitingForSize = true
        if let size { return startStream(on: channel, size: size) }
        later(Self.sizePatience) {
            $0.report("macOS names no size for the virtual display")
            $0.failed(on: channel)
        }
    }

    private func startStream(on channel: SenderChannel, size: ShownSize) {
        cancelRetry()
        guard let display, !channel.hasEnded else { return }
        isWaitingForSize = false
        let stream = StreamSender(channel, display: display.displayID, size: size, options: options)
        stream.onCaptureEnd = { [weak self, weak stream] error in
            self?.queue.async { if let stream { self?.captureEnded(error, of: stream) } }
        }
        stream.onFirstFrame = { [weak self, weak stream] in
            let time = Self.seconds
            self?.queue.async {
                guard let self, let stream, stream === self.stream else { return }
                self.cancelRetry()
                self.patience.showed(at: time)
            }
        }
        stream.onSecond = { [weak self, weak stream, weak channel] second in
            self?.queue.async {
                // It may cross with the end of its stream.
                guard let self, let stream, stream === self.stream, let channel else { return }
                self.onSecond?(channel, second)
            }
        }
        self.stream = stream
        stream.start()
        checkLater(stream, on: channel)
    }

    /// macOS can hang without an error, and the iMac would wait for its picture for ever.
    private func checkLater(_ stream: StreamSender, on channel: SenderChannel) {
        later(Self.capturePatience) {
            // A still display may bring no frame for as long as it likes.
            guard stream === $0.stream, !stream.isCaptureAlive else { return }
            // Neither does one that sleeps, perhaps without a report yet.
            if $0.displaySleeps { return $0.checkLater(stream, on: channel) }
            $0.report("macOS says nothing about the display since the start of the capture")
            $0.failed(on: channel, isSilent: true)
        }
    }

    private var displaySleeps: Bool { CGDisplayIsAsleep(display?.displayID ?? CGMainDisplayID()) != 0 }

    private func failed(on channel: SenderChannel, hasWaited: Bool = false, isSilent: Bool = false) {
        guard !channel.hasEnded else { return }
        let answer = patience.failed(at: Self.seconds, displaySleeps: displaySleeps, hasWaited: hasWaited, isSilent: isSilent)
        if answer == .giveUp {
            hide(on: channel)
            onProblem?(.failed)
            return
        }
        report("no picture for now: \(answer)")
        endStream()
        if !news.isOn { send(news.use(.display)) }
        switch answer {
        case .tryAgain(let time): later(time) { $0.start(on: channel) }
        case .lookAgain(let time): later(time) { $0.failed(on: channel, hasWaited: true) }
        case .waitForWaking, .giveUp: break
        }
    }

    /// `endStream` calls it off. There is only one at a time: a second report that the display woke starts the picture again
    /// while the first start still waits.
    private func later(_ time: TimeInterval, _ action: @escaping (SenderPicture) -> Void) {
        cancelRetry()
        let retry = DispatchWorkItem { [weak self] in self.map(action) }
        self.retry = retry
        queue.asyncAfter(deadline: .now() + time, execute: retry)
    }

    private func cancelRetry() {
        retry?.cancel()
        retry = nil
    }

    private func endStream() {
        cancelRetry()
        isWaitingForSize = false
        guard let stream else { return }
        // Before `stop`, which can take seconds. A second that is already on its way finds another `stream` or none.
        if let channel { onSecond?(channel, nil) }
        stream.stop()
        self.stream = nil
    }

    private func capture(_ size: ShownSize) {
        log("the display shows \(size.text)")
        self.size = size
        patience.displayChanged(at: Self.seconds)
        if let stream {
            stream.follow(size)
        } else if isWaitingForSize, let channel {
            startStream(on: channel, size: size)
        }
        if showsPattern { showPattern(in: size) }
    }

    private func save(_ size: DisplaySize?, for publicKey: Data) {
        sizes[publicKey] = size
        settings?.set(sizes.stored, forKey: Self.sizesKey)
    }

    private func captureEnded(_ error: Error, of stream: StreamSender) {
        guard stream === self.stream, let channel else { return }
        report("macOS ended the capture: \(error)")
        var reason = error, isFormatRefused = false
        if case ScreenCapture.Failure.formatRefused(let inner) = error { (reason, isFormatRefused) = (inner, true) }
        if (reason as? SCStreamError)?.code == .userStopped {
            hide(on: channel)
            onProblem?(.stoppedByUser)
        } else {
            // As after a change of the size, which can fail once as well. The next capture starts in full color.
            if isFormatRefused { patience.displayChanged(at: Self.seconds) }
            failed(on: channel)
        }
    }

    /// Every new virtual display, and every other iMac, starts with the size that its user picked before.
    private func watchSize(of display: VirtualDisplay, for publicKey: Data) {
        guard watcher == nil || sizeOwner != publicKey else { return }
        stopWatching()
        let watcher = DisplaySizeWatcher(display, saved: sizes[publicKey], queue: queue)
        watcher.onCapture = { [weak self] in self?.capture($0) }
        watcher.onDisturbed = { [weak self] in
            guard let self else { return }
            self.patience.displayChanged(at: Self.seconds)
        }
        watcher.onSave = { [weak self] size in
            guard let self, let owner = self.sizeOwner else { return }
            self.save(size, for: owner)
        }
        self.watcher = watcher
        sizeOwner = publicKey
        watcher.start()
    }

    private func stopWatching() {
        watcher?.stop()
        watcher = nil
        sizeOwner = nil
        size = nil
    }

    private func prepareDisplay(for publicKey: Data) -> Bool {
        // A sleep can take it away.
        if let id = display?.displayID, !waitForDisplays(upTo: 3, until: { isOnline(id) }) {
            log("virtual display \(id) is gone")
            closePattern()
            stopWatching()
            display = nil
        }
        if display == nil {
            display = VirtualDisplay(name: "iMac", serial: Self.serial)
            guard let display else {
                report("macOS did not create the virtual display")
                return false
            }
            log("virtual display \(display.displayID) created")
        }
        if let display { watchSize(of: display, for: publicKey) }
        return true
    }

    private func showPattern(in size: ShownSize) {
        guard let id = display?.displayID, pattern?.size != size else { return }
        closePattern()
        // AppKit learns of a new display or size a little later than Core Graphics.
        for _ in 0 ..< 20 {
            if let window = DispatchQueue.main.sync(execute: { PatternWindow(on: id, in: size) }) {
                pattern = (window, size)
                return
            }
            usleep(100_000)
        }
        log("cannot show the pattern on display \(id)")
    }

    private func removeDisplay() {
        // The capture would otherwise fail, and the iMac would keep the last picture meanwhile.
        if news.isOn, let channel { hide(on: channel) }
        closePattern()
        stopWatching()
        guard let id = display?.displayID else { return }
        if let edge = VirtualDisplay.sharedEdge { settings?.set(edge.stored, forKey: VirtualDisplay.sharedEdgeKey) }
        display = nil
        log(waitForDisplays(upTo: 10) { !isOnline(id) } ? "virtual display \(id) removed"
            : "virtual display \(id) is still there")
    }

    private func closePattern() {
        if let pattern { DispatchQueue.main.sync { pattern.window.close() } }
        pattern = nil
    }
}
