import AppKit
import CableCore
import Network

/// Shows this Mac's picture on the iMac. `ConnectionPolicy` decides what happens. This reports events to it and
/// carries out its commands.
///
/// Set `onChange`, then call `start`. All calls work from any thread and return at once.
final class SenderRun: @unchecked Sendable {
    struct Options {
        var stream = StreamSender.Options()
        var pattern = false
        var loopback = false
        /// Stands in for one click on "Connect display", as soon as an iMac is found.
        var ask = false
        /// Ends the run by itself.
        var seconds: Double?
        /// The connection stays while the display is disconnected, for the keyboard and trackpad.
        var sharesInput = InputDefaults.share
        /// Starts as if the user had disconnected the display, whatever `settings` say.
        var startsPaused = false
    }

    /// Everything that the menu and the window show.
    struct Status: Equatable {
        /// The iMacs that are announced now.
        var receivers: [FoundReceiver] = []
        var problem: SearchProblem?
        /// Nil until the first look.
        var hasCable: Bool?
        /// The approved iMacs. `Identity.id(of:)` of a key is the `id` of the iMac.
        var approved: [Peer] = []
        /// The user disconnected the display.
        var isPaused = false
        /// The iMac that `connection` is about. For all others, it is `none`.
        var id: String?
        var connection = IMacLink.Connection.none
        /// What the picture is like when connected and not paused.
        var picture = IMacLink.Picture.on
        /// The present size of the virtual display.
        var size = DisplaySizes.standard
    }

    /// For the brightness of the iMac, in the order in which it happens.
    enum BrightnessEvent {
        /// The iMac with this key takes `brightness` messages, and shows this Mac's picture or not. Again when that changed.
        case ready(iMac: Data, isDisplayOn: Bool)
        case received(BrightnessMessage)
        /// The connected iMac has an app that knows nothing of brightness, or it does after all.
        case outdated(Bool)
        /// The connection ended.
        case ended
        /// This Mac's displays went to sleep, or woke.
        case asleep(Bool)
    }

    /// For controlling the iMac, in the order in which it happens. Without `Options.sharesInput`, only `screenOff` comes.
    enum InputLink {
        /// The iMac's answer to this Mac, which wants to control it. Only after `ready` does `channel` take input.
        case answer(InputReadiness, SenderChannel)
        /// This Mac wants to control the iMac, whose app is too old for that.
        case outdated
        /// The connection ended, or carries something else now.
        case ended
        /// This Mac is locked, its screens sleep or another user has it, or none of them any more.
        case screenOff(Bool)
    }

    private static let pausedKey = "isPaused"

    /// Called on a queue of its own whenever something changed.
    var onChange: ((Status) -> Void)?
    /// Called on the same queue. Set it before `start`.
    var onBrightness: ((BrightnessEvent) -> Void)?
    /// Called on the same queue. Set it before `start`.
    var onInput: ((InputLink) -> Void)?
    /// Called on the same queue, apart from `onChange` because it changes every second. Nil without a connection. Set it before `start`.
    var onPerformance: ((Performance?) -> Void)?

    private let options: Options
    private let settings: UserDefaults?
    private let browser: ReceiverBrowser
    private let picture: SenderPicture
    private let power = PowerState()
    private let queue = DispatchQueue(label: "dev.lendlight.sender.run", qos: .userInitiated)

    // Only used on `queue`.
    private var policy: ConnectionPolicy
    private var credentials: Credentials
    private var status = Status()
    private var progress = LinkProgress()
    private var attempt: ConnectionAttempt?
    private var channel: SenderChannel?
    /// The numbers of `channel`.
    private var performance: Performance? {
        didSet { if performance != oldValue { onPerformance?(performance) } }
    }
    /// The policy wants the display on `channel`, whose speed test isn't over yet.
    private var isPictureWaiting = false
    /// No `found` before this time.
    private var nextLook = DispatchTime.now()
    private var isCaptureAllowed = true
    private var hasAsked = false
    private var isStopping = false
    private var goodbyeTime = DispatchTime.now()
    private var timer: DispatchSourceTimer?
    private var wakeObserver: NSObjectProtocol?
    private var screen = MacScreen()
    private var sleepCheck = SleepCheck()
    private var isLocked = false, isSwitchedAway = false
    private let lockedDisplay = PowerAssertion(.display, reason: "Lendlight shows the lock screen on the iMac")
    private var lastReport = ""

    /// `settings` keeps the pause and the display sizes. Nil forgets them, for tests.
    init(_ options: Options, credentials: Credentials, settings: UserDefaults?) {
        self.options = options
        self.credentials = credentials
        self.settings = settings
        policy = ConnectionPolicy(isPaused: options.startsPaused || settings?.bool(forKey: Self.pausedKey) ?? false,
                                  sharesInput: options.sharesInput)
        browser = ReceiverBrowser(loopback: options.loopback)
        picture = SenderPicture(options.stream, showsPattern: options.pattern, settings: settings)
    }

    func start() {
        browser.onChange = { [weak self] _ in self?.lookSoon() }
        picture.onProblem = { [weak self] problem in
            self?.onQueue {
                switch problem {
                case .stoppedByUser:
                    log("the user stopped the capture")
                    $0.apply(.userDisconnect)
                case .failed:
                    $0.checkCapture()
                    // Without the permission, that was the reason, and the policy knows it now.
                    if $0.isCaptureAllowed { $0.captureFailed() }
                }
            }
        }
        picture.onSecond = { [weak self] channel, second in
            self?.onQueue {
                // It may be about a connection that has ended meanwhile.
                guard $0.channel === channel else { return }
                $0.performance?.second = second
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in self?.onQueue { $0.macWoke() } }
        power.onEvent = { [weak self] in self?.screenChanged($0) }
        power.start()
        onQueue { run in
            if run.policy.isPaused { log("the display was disconnected by the user") }
            run.checkCapture()
            run.browser.start()
            // Screens and the permission change without a word, and an iMac may be free again for a while.
            let timer = DispatchSource.makeTimerSource(queue: run.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
            timer.setEventHandler { [weak run] in run?.look() }
            timer.resume()
            run.timer = timer
        }
    }

    /// For the clicks of the user: `userConnect`, `userDisconnect` and `cancel`. To forget an iMac, call `forget`, which also
    /// removes its key. This class reports the other events.
    func handle(_ event: ConnectionPolicy.Event) {
        onQueue { $0.apply(event) }
    }

    /// Only after `BrightnessEvent.ready`. A message for a connection that has ended meanwhile is dropped.
    func send(_ message: BrightnessMessage) {
        onQueue {
            // The iMac heard that the screen sleeps, so a level can't be meant any more.
            if case .source = message, $0.sleepCheck.isAsleep { return }
            $0.channel?.transmit(Message(type: .brightness, payload: message.encoded()))
        }
    }

    /// `PowerState` reports these.
    func screenChanged(_ event: MacScreen.Event) {
        onQueue { $0.follow(event) }
    }

    /// Removes the iMac from the approved ones, with its display size, and disconnects from it, without a pause. It connects again only after a click.
    func forget(_ id: String) {
        onQueue {
            $0.removeKey(of: id)
            $0.apply(.userForget(id: id))
        }
    }

    /// Ends the connection. Calls `done` when the virtual display is gone, each time it is called. Nothing happens after that.
    func stop(done: @escaping () -> Void) {
        queue.async { [self] in
            if !isStopping {
                isStopping = true
                // The process may end after `done`, and the iMac should still hear the goodbye.
                if channel != nil { goodbyeTime = .now() + .milliseconds(100) }
                timer?.cancel()
                wakeObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
                browser.stop()
                DispatchQueue.main.async { self.power.stop() }
                lockedDisplay.release()
                disconnect()
            }
            picture.end { self.queue.asyncAfter(deadline: self.goodbyeTime, execute: done) }
        }
    }

    private func onQueue(_ action: @escaping (SenderRun) -> Void) {
        queue.async { [weak self] in
            guard let self, !self.isStopping else { return }
            action(self)
            self.publish()
        }
    }

    // MARK: Events, on `queue`

    /// Returns whether the policy wants another try later.
    @discardableResult
    private func apply(_ event: ConnectionPolicy.Event) -> Bool {
        perform(policy.handle(.otherScreens(present: VirtualDisplay.hasOtherScreen)))
        // These may create the virtual display.
        switch event {
        case .connected, .userConnect: checkCapture()
        default: break
        }
        let wasPaused = policy.isPaused
        let commands = policy.handle(event)
        perform(commands)
        // Between two tries, there is nothing to disconnect.
        let isEnd = event == .cancel || event == .userDisconnect || progress.id.map { event == .userForget(id: $0) } == true
        if isEnd, attempt == nil, channel == nil { progress.stopped() }
        if policy.isPaused != wasPaused {
            log(policy.isPaused ? "the user disconnected the display" : "the user connected the display")
            settings?.set(policy.isPaused, forKey: Self.pausedKey)
        }
        return commands.contains { if case .retry = $0 { true } else { false } }
    }

    private func perform(_ commands: [ConnectionPolicy.Command]) {
        for command in commands {
            switch command {
            case .connect(let id):
                connect(to: id)
            case .disconnect:
                disconnect()
            case .retry(let time):
                nextLook = .now() + time
                queue.asyncAfter(deadline: nextLook) { [weak self] in self?.lookSoon() }
            case .removeDisplay(let time):
                picture.removeDisplay(after: time)
            case .keepDisplay:
                picture.keepDisplayForNow()
            case .use(let mode):
                use(mode)
            case .forget(let id):
                removeKey(of: id)
            case .none:
                break
            }
        }
    }

    private func use(_ mode: ConnectionPolicy.Mode) {
        guard let channel else { return }
        channel.wantsInput(mode == .input)
        if mode != .input { onInput?(.ended) }
        isPictureWaiting = mode == .display && performance?.cableSpeed == .measuring
        switch mode {
        case .display:
            status.picture = .on
            // Creating the virtual display during the test would make the cable look slower. One that is still there from the
            // connection before has to stay, which `show` would see to.
            if isPictureWaiting { return picture.keepDisplayForNow() }
            // The policy has already ended the pause.
            picture.show(on: channel, screen: currentScreen())
        // The channel asks for input once the picture is off.
        case .idle, .input:
            picture.showNothing(on: channel)
        }
    }

    private func captureFailed() {
        apply(.captureFailed)
        status.picture = .failed
    }

    /// Never asks the user.
    private func checkCapture() {
        let isAllowed = CGPreflightScreenCaptureAccess()
        guard isAllowed != isCaptureAllowed else { return }
        isCaptureAllowed = isAllowed
        log("Screen Recording is \(isAllowed ? "allowed" : "not allowed, so there is no picture")")
        status.picture = isAllowed ? .on : .notAllowed
        perform(policy.handle(.mayCapture(isAllowed)))
    }

    // MARK: The lock screen and sleep, on `queue`

    /// The clock of `screen`. It goes on while the Mac sleeps.
    private static var seconds: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    private func follow(_ event: MacScreen.Event) {
        log("this Mac: \(event)")
        let time = Self.seconds
        screen.handle(event, at: time)
        defer { onInput?(.screenOff(isLocked || isSwitchedAway || sleepCheck.isAsleep)) }
        switch event {
        case .locked:
            isLocked = true
        case .switchedAway:
            isSwitchedAway = true
        case .switchedBack:
            isSwitchedAway = false
        case .slept:
            sleepCheck.reported(isAsleep: true, at: time)
            // No frame may follow the news.
            picture.displaySlept()
            reportScreen()
            onBrightness?(.asleep(true))
        case .woke:
            sleepCheck.reported(isAsleep: false, at: time)
            // The iMac's screen needs a moment to wake, so tell it first.
            reportScreen()
            checkCapture()
            picture.displayWoke()
            onBrightness?(.asleep(false))
            apply(.woke)
        case .unlocked:
            isLocked = false
            if sleepCheck.isWokenByUnlocking { follow(.woke) }
        default:
            break
        }
    }

    private func macWoke() {
        if sleepCheck.isWokenWithTheMac(VirtualDisplay.sleepState) { follow(.woke) } else { apply(.woke) }
    }

    /// Makes up for a report that macOS left out. Call it about once a second.
    private func checkSleep() {
        guard sleepCheck.looked(at: VirtualDisplay.sleepState, time: Self.seconds) else { return }
        log("macOS left out a report")
        follow(sleepCheck.isAsleep ? .woke : .slept)
    }

    private func currentScreen() -> ScreenStatus {
        screen.handle(.connection(isOpen: channel != nil, isPaused: policy.isPaused, picture: status.picture), at: Self.seconds)
        return screen.status
    }

    /// Call it when anything may have changed, and once a second, because the time of the lock screen runs out.
    private func reportScreen() {
        picture.report(currentScreen())
        if let rest = screen.timeToStayAwake(at: Self.seconds) { lockedDisplay.hold(for: rest) } else { lockedDisplay.release() }
    }

    // MARK: Looking for the iMac, on `queue`

    private func lookSoon() {
        onQueue { $0.look() }
    }

    private func look() {
        guard !isStopping else { return }
        checkSleep()
        perform(policy.handle(.otherScreens(present: VirtualDisplay.hasOtherScreen)))
        if !isCaptureAllowed { checkCapture() }
        defer { publish() }
        let findings = browser.findings
        if status.problem != findings.problem {
            log(findings.problem.map { "\($0): macOS doesn't let this app use the local network" }
                ?? "the local network is allowed again")
        }
        status.problem = findings.problem
        // The user can change it in System Settings. Without a virtual display, nothing shows it.
        status.size = VirtualDisplay.presentSize ?? DisplaySizes.standard
        status.receivers = findings.receivers
        let wasWithoutCable = status.hasCable == false
        status.hasCable = findings.cables.map { !$0.isEmpty }
        guard let cables = findings.cables else { return }
        // As after sleep, earlier failures say nothing about now.
        if wasWithoutCable, !cables.isEmpty { apply(.woke) }
        let ready = findings.receivers.filter { $0.state == Announcement.State.ready.rawValue }
        progress.looked(announced: Set(findings.receivers.map(\.id)), ready: Set(ready.map(\.id)), hasCable: !cables.isEmpty)
        guard attempt == nil, channel == nil, .now() >= nextLook else { return }

        if options.ask, !hasAsked, let first = ready.first {
            hasAsked = true
            apply(.userConnect(id: first.id))
            return
        }
        for receiver in ready { apply(.found(id: receiver.id, trusted: !approved(receiver.id).isEmpty)) }
        guard attempt == nil else { return }
        if cables.isEmpty {
            report("no direct cable found, still looking")
        } else if findings.receivers.isEmpty {
            report("no Lendlight Display found, still looking")
        } else if ready.isEmpty {
            report("the iMac is in use, waiting until it is free")
        } else {
            report("found an iMac, waiting for a click on this Mac")
        }
    }

    /// The approved iMacs with this `id`, at most one except for tests over loopback, where nothing is announced.
    private func approved(_ id: String) -> [Peer] {
        credentials.trusted.all.filter { options.loopback || Identity.id(of: $0.publicKey) == id }
    }

    private func removeKey(of id: String) {
        for peer in approved(id) {
            save { try $0.forget(peer.publicKey) }
            picture.forgetSize(for: peer.publicKey)
        }
    }

    private func save(_ change: (inout Credentials) throws -> Void) {
        do { try change(&credentials) } catch { log("cannot save the approved iMacs: \(error)") }
    }

    // MARK: The connection, on `queue`

    private func connect(to id: String) {
        progress.trying(id)
        guard let receiver = browser.findings.receivers.first(where: { $0.id == id }) else {
            return onQueue { if $0.attempt == nil, $0.progress.id == id { $0.failed() } }
        }
        let attempt = ConnectionAttempt(receiver, browser: browser)
        self.attempt = attempt
        attempt.onAsking = { [weak self, weak attempt] in
            self?.onQueue {
                guard let attempt, $0.attempt === attempt else { return }
                log("waiting for a click on Allow on the iMac")
                $0.progress.asking()
            }
        }
        let credentials = credentials, mayAsk = policy.mayAsk, announcedID = options.loopback ? nil : id
        Thread.detachNewThread { [weak self] in
            let outcome = attempt.run(credentials: credentials, announcedID: announcedID, mayAsk: mayAsk)
            guard let self else { return }
            self.queue.async {
                guard self.attempt === attempt, !self.isStopping else {
                    if case .allowed(let connection, _, _, _) = outcome { connection.cancel() }
                    return
                }
                self.attempt = nil
                self.finished(outcome, with: receiver)
                self.publish()
            }
        }
    }

    private func finished(_ outcome: ConnectionAttempt.Outcome, with receiver: FoundReceiver) {
        switch outcome {
        case .allowed(let connection, let peer, let panel, let keys):
            lastReport = ""
            log("connected to \(connection.endpoint) on \(receiver.interface.name), the iMac allowed this Mac")
            save { try $0.trust(peer) }
            let channel = SenderChannel(connection, to: peer, panel: panel, keys: keys)
            open(channel, to: receiver.id)
            progress.connected()
            apply(.connected)
            queue.asyncAfter(deadline: .now() + ConnectionPolicy.timeToLast) { [weak self, weak channel] in
                self?.onQueue { if let channel, $0.channel === channel { $0.apply(.lasted) } }
            }
        case .refused(let reason):
            report("refused: \(reason)")
            progress.refused(reason)
            apply(.refused(reason))
        case .failed(let text, let refusal):
            report("\(text), still trying")
            failed(unprovenRefusal: refusal)
        case .lostWhileAsking(let text):
            report("the connection ended while the iMac asked: \(text)")
            lost()
        }
    }

    private func open(_ channel: SenderChannel, to id: String) {
        self.channel = channel
        performance = Performance()
        isPictureWaiting = false
        channel.onRequest = { [weak self, weak channel] request in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                log("the iMac's user asks: \(request)")
                $0.apply(request == .showDisplay ? .userConnect(id: id) : .userDisconnect)
            }
        }
        channel.onBrightnessReady = { [weak self, weak channel] isDisplayOn in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                $0.onBrightness?(.ready(iMac: channel.iMac.publicKey, isDisplayOn: isDisplayOn))
            }
        }
        channel.onOutdated = { [weak self, weak channel] isOutdated in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                $0.onBrightness?(.outdated(isOutdated))
            }
        }
        channel.onBrightness = { [weak self, weak channel] message in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                $0.onBrightness?(.received(message))
            }
        }
        channel.onReadiness = { [weak self, weak channel] readiness in
            self?.onQueue {
                // The user may have connected the display meanwhile.
                guard let channel, $0.channel === channel, channel.isForInput else { return }
                log("control of the iMac: \(readiness)")
                $0.onInput?(.answer(readiness, channel))
            }
        }
        channel.onInputOutdated = { [weak self, weak channel] in
            self?.onQueue {
                guard let channel, $0.channel === channel, channel.isForInput else { return }
                $0.onInput?(.outdated)
            }
        }
        channel.onCableSpeed = { [weak self, weak channel] speed in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                log("cable speed: \(speed.text)")
                $0.performance?.cableSpeed = speed
                guard $0.isPictureWaiting else { return }
                $0.isPictureWaiting = false
                $0.picture.show(on: channel, screen: $0.currentScreen())
            }
        }
        channel.onEnd = { [weak self, weak channel] reason in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                log("connection lost: \(reason)")
                $0.channel = nil
                $0.performance = nil
                $0.picture.connectionEnded()
                $0.onBrightness?(.ended)
                $0.onInput?(.ended)
                $0.lost()
            }
        }
        channel.start()
    }

    private func lost() {
        progress.ended(willRetry: apply(.lost))
    }

    private func failed(unprovenRefusal: Reason? = nil) {
        progress.failed(unprovenRefusal: unprovenRefusal, willRetry: apply(.failed))
    }

    /// Ends the connection or the try, without an event for the policy.
    private func disconnect() {
        attempt?.cancel()
        attempt = nil
        if let channel {
            channel.close()
            picture.connectionEnded()
            onBrightness?(.ended)
            onInput?(.ended)
        }
        channel = nil
        performance = nil
        progress.stopped()
    }

    // MARK: Reporting, on `queue`

    private var published: Status?

    private func publish() {
        reportScreen()
        status.isPaused = policy.isPaused
        status.id = progress.id
        status.connection = progress.connection
        status.approved = credentials.trusted.all
        guard status != published else { return }
        published = status
        onChange?(status)
    }

    /// Repeats nothing, so that a long search doesn't fill the log.
    private func report(_ status: String) {
        if status != lastReport { log(status) }
        lastReport = status
    }
}

/// Runs the sender until it is stopped, then ends the process.
func runSender(_ options: SenderRun.Options, credentials: Credentials) -> Never {
    // A test over loopback doesn't change what the user chose.
    let run = SenderRun(options, credentials: credentials, settings: options.loopback ? nil : .standard)
    let stop = {
        run.stop { exit(0) }
        // The virtual display must not stay behind if macOS never answers.
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { exit(1) }
    }
    let signals = onStopSignals {
        log("stopped")
        stop()
    }
    if let seconds = options.seconds {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            log("stopped after \(seconds) seconds")
            stop()
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // The keys and the level are the Mac's real ones.
    let brightness = options.loopback ? nil : MainActor.assumeIsolated {
        SenderBrightness(settings: .standard, asksForPermission: false) { run.send($0) }
    }
    run.onBrightness = { event in
        DispatchQueue.main.async { MainActor.assumeIsolated { brightness?.handle(event) } }
    }
    run.start()
    withExtendedLifetime(signals) { app.run() }
    exit(1)
}
