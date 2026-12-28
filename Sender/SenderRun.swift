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
    }

    /// Everything that the menu and the window show.
    struct Status: Equatable {
        enum Connection: Equatable {
            case none, connecting
            /// The iMac asks its user.
            case asking
            case connected
            /// It was connected, and the cable is still there.
            case lost
            /// The Mac waits for a click, or after `busy` until the iMac is free.
            case refused(Reason)
        }
        enum Picture: Equatable { case on, notAllowed, failed }

        /// The iMacs that are announced now.
        var receivers: [FoundReceiver] = []
        var problem: SearchProblem?
        /// Nil until the first look.
        var hasCable: Bool?
        /// The approved iMacs. `Identity.id(of:)` of a key is the `id` of the iMac.
        var approved: [Peer] = []
        /// The user disconnected the display.
        var isPaused = false
        /// The iMac that `connection` is about.
        var id: String?
        var connection = Connection.none
        /// A refusal in the last try without a proof of who refused. The Mac goes on trying, but `version` can well
        /// be true: an iMac with another version can't prove anything.
        var unprovenRefusal: Reason?
        /// What the picture is like when connected and not paused.
        var picture = Picture.on
    }

    private static let pausedKey = "isPaused"

    /// Called on a queue of its own whenever something changed.
    var onChange: ((Status) -> Void)?

    private let options: Options
    private let settings: UserDefaults?
    private let browser: ReceiverBrowser
    private let picture: SenderPicture
    private let queue = DispatchQueue(label: "dev.lendlight.sender.run", qos: .userInitiated)

    // Only used on `queue`.
    private var policy: ConnectionPolicy
    private var credentials: Credentials
    private var status = Status()
    private var attempt: ConnectionAttempt?
    private var channel: SenderChannel?
    /// No `found` before this time.
    private var nextLook = DispatchTime.now()
    private var isCaptureAllowed = true
    private var hasAsked = false
    private var isStopping = false
    private var timer: DispatchSourceTimer?
    private var wakeObserver: NSObjectProtocol?
    private var lastReport = ""

    /// `settings` keeps the pause. Nil forgets it, for tests.
    init(_ options: Options, credentials: Credentials, settings: UserDefaults?) {
        self.options = options
        self.credentials = credentials
        self.settings = settings
        policy = ConnectionPolicy(isPaused: settings?.bool(forKey: Self.pausedKey) ?? false)
        browser = ReceiverBrowser(loopback: options.loopback)
        picture = SenderPicture(options.stream, showsPattern: options.pattern)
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
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in self?.handle(.woke) }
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

    /// For the clicks of the user: `userConnect`, `userDisconnect` and `cancel`. This class reports the other events.
    func handle(_ event: ConnectionPolicy.Event) {
        onQueue { $0.apply(event) }
    }

    /// Ends the connection. Calls `done` when the virtual display is gone. Nothing happens after that.
    func stop(done: @escaping () -> Void) {
        queue.async { [self] in
            guard !isStopping else { return }
            isStopping = true
            timer?.cancel()
            wakeObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
            browser.stop()
            disconnect()
            picture.end(done: done)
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

    private func apply(_ event: ConnectionPolicy.Event) {
        perform(policy.handle(.otherScreens(present: VirtualDisplay.hasOtherScreen)))
        // These may create the virtual display.
        switch event {
        case .connected, .userConnect: checkCapture()
        default: break
        }
        let wasPaused = policy.isPaused
        perform(policy.handle(event))
        // Between two tries, there is nothing to end.
        if event == .cancel || event == .userDisconnect, attempt == nil, channel == nil { status.connection = .none }
        if policy.isPaused != wasPaused {
            log(policy.isPaused ? "the user disconnected the display" : "the user connected the display")
            settings?.set(policy.isPaused, forKey: Self.pausedKey)
        }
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
                forget(id)
            case .none:
                break
            }
        }
    }

    private func use(_ mode: ConnectionPolicy.Mode) {
        guard let channel else { return }
        switch mode {
        case .display:
            status.picture = .on
            picture.show(on: channel)
        // Control of the iMac comes later, and nothing asks for `input` until then.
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

    // MARK: Looking for the iMac, on `queue`

    private func lookSoon() {
        onQueue { $0.look() }
    }

    private func look() {
        guard !isStopping else { return }
        perform(policy.handle(.otherScreens(present: VirtualDisplay.hasOtherScreen)))
        if !isCaptureAllowed { checkCapture() }
        defer { publish() }
        let findings = browser.findings
        if status.problem != findings.problem {
            log(findings.problem.map { "\($0): macOS doesn't let this app use the local network" }
                ?? "the local network is allowed again")
        }
        status.problem = findings.problem
        status.receivers = findings.receivers
        let wasWithoutCable = status.hasCable == false
        status.hasCable = findings.cables.map { !$0.isEmpty }
        guard let cables = findings.cables else { return }
        // As after sleep, earlier failures say nothing about now.
        if wasWithoutCable, !cables.isEmpty { apply(.woke) }
        // With the cable out, this is no longer the connection that was lost.
        if cables.isEmpty, status.connection == .lost { status.connection = .none }
        guard attempt == nil, channel == nil, .now() >= nextLook else { return }

        let ready = findings.receivers.filter { $0.state == Announcement.State.ready.rawValue }
        if options.ask, !hasAsked, let first = ready.first {
            hasAsked = true
            return apply(.userConnect(id: first.id))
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

    private func forget(_ id: String) {
        for peer in approved(id) { save { try $0.forget(peer.publicKey) } }
    }

    private func save(_ change: (inout Credentials) throws -> Void) {
        do { try change(&credentials) } catch { log("cannot save the approved iMacs: \(error)") }
    }

    // MARK: The connection, on `queue`

    private func connect(to id: String) {
        if status.id != id || status.connection != .lost { status.connection = .connecting }
        status.id = id
        guard let receiver = browser.findings.receivers.first(where: { $0.id == id }) else {
            return onQueue { if $0.attempt == nil, $0.status.id == id { $0.failed() } }
        }
        let attempt = ConnectionAttempt(receiver, browser: browser)
        self.attempt = attempt
        attempt.onAsking = { [weak self, weak attempt] in
            self?.onQueue {
                guard let attempt, $0.attempt === attempt else { return }
                log("waiting for a click on Allow on the iMac")
                $0.status.connection = .asking
            }
        }
        let credentials = credentials, mayAsk = policy.mayAsk, announcedID = options.loopback ? nil : id
        Thread.detachNewThread { [weak self] in
            let outcome = attempt.run(credentials: credentials, announcedID: announcedID, mayAsk: mayAsk)
            guard let self else { return }
            self.queue.async {
                guard self.attempt === attempt, !self.isStopping else {
                    if case .allowed(let connection, _) = outcome { connection.cancel() }
                    return
                }
                self.attempt = nil
                self.finished(outcome, with: receiver)
                self.publish()
            }
        }
    }

    private func finished(_ outcome: ConnectionAttempt.Outcome, with receiver: FoundReceiver) {
        status.unprovenRefusal = nil
        switch outcome {
        case .allowed(let connection, let peer):
            lastReport = ""
            log("connected to \(connection.endpoint) on \(receiver.interface.name), the iMac allowed this Mac")
            save { try $0.trust(peer) }
            open(SenderChannel(connection), to: receiver.id)
            status.connection = .connected
            apply(.connected)
        case .refused(let reason):
            report("refused: \(reason)")
            status.connection = .refused(reason)
            apply(.refused(reason))
        case .failed(let text, let refusal):
            report("\(text), still trying")
            status.unprovenRefusal = refusal
            failed()
        case .lostWhileAsking(let text):
            report("the connection ended while the iMac asked: \(text)")
            lost()
        }
    }

    private func open(_ channel: SenderChannel, to id: String) {
        self.channel = channel
        channel.onRequest = { [weak self, weak channel] request in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                log("the iMac's user asks: \(request)")
                $0.apply(request == .showDisplay ? .userConnect(id: id) : .userDisconnect)
            }
        }
        channel.onEnd = { [weak self, weak channel] reason in
            self?.onQueue {
                guard let channel, $0.channel === channel else { return }
                log("connection lost: \(reason)")
                $0.channel = nil
                $0.picture.connectionEnded()
                $0.status.connection = .lost
                $0.lost()
            }
        }
        channel.start()
    }

    private func lost() {
        // The question isn't open any more, but nothing was connected either.
        if status.connection == .asking { status.connection = .connecting }
        apply(.lost)
        settle()
    }

    private func failed() {
        apply(.failed)
        settle()
    }

    /// The policy may want no other try.
    private func settle() {
        if attempt == nil, .now() >= nextLook { status.connection = .none }
    }

    /// Ends the connection or the try, without an event for the policy.
    private func disconnect() {
        attempt?.cancel()
        attempt = nil
        if let channel {
            channel.close()
            picture.connectionEnded()
        }
        channel = nil
        status.connection = .none
    }

    // MARK: Reporting, on `queue`

    private var published: Status?

    private func publish() {
        status.isPaused = policy.isPaused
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
    run.start()
    withExtendedLifetime(signals) { app.run() }
    exit(1)
}
