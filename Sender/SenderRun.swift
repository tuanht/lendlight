import AppKit
import CableCore
import Network
import os

/// Finds the receiver, shows the virtual display on it, and starts again whenever the connection
/// is lost. `run` works on its own thread, because the virtual display makes its caller wait.
final class SenderRun {
    struct Options {
        var stream = StreamSender.Options()
        var pattern = false
        var loopback = false
        /// Stands in for a click on "Connect display": the first connection may make the iMac ask its user.
        var ask = false
        /// Ends the run by itself.
        var seconds: Double?
    }

    /// How long the virtual display stays without a connection, so that windows don't move at once.
    private static let displayPatience: Duration = .seconds(10)
    /// macOS remembers the place and size of the screen by it. Later each iMac gets its own.
    private static let serial: UInt32 = 1

    private let options: Options
    private struct State {
        var isStopping = false
        var approval: SenderApproval?
        var stream: StreamSender?
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    private let browser: ReceiverBrowser

    // Only used on the thread of `run`.
    private var credentials: Credentials
    private var mayAsk: Bool
    /// These wait for the next click, by their `FoundReceiver.id`.
    private var refused: Set<String> = []
    private var display: VirtualDisplay?
    private var pattern: PatternWindow?
    private var lastStatus = ""

    init(_ options: Options, credentials: Credentials) {
        self.options = options
        self.credentials = credentials
        mayAsk = options.ask
        browser = ReceiverBrowser(loopback: options.loopback)
    }

    /// Lets `run` return, from any thread.
    func stop() {
        state.withLockUnchecked {
            $0.isStopping = true
            $0.approval?.cancel()
            $0.stream?.finish(.stopped)
        }
    }

    private var isStopping: Bool { state.withLockUnchecked { $0.isStopping } }

    /// Returns after `stop`, or when the user closed the picture on the iMac. The virtual display is gone then.
    func run() {
        var lastProblem: SearchProblem?
        browser.onChange = { findings in
            guard findings.problem != lastProblem else { return }
            lastProblem = findings.problem
            log(findings.problem.map { "\($0): macOS doesn't let this app use the local network" }
                ?? "the local network is allowed again")
        }
        browser.start()
        defer { browser.stop() }

        var lastConnected = ContinuousClock.now
        while !isStopping {
            guard let connection = connect() else {
                if display != nil, ContinuousClock.now - lastConnected > Self.displayPatience {
                    log("no connection for 10 seconds, removing the virtual display")
                    removeDisplay()
                }
                pause(0.5)
                continue
            }
            lastStatus = ""
            guard prepareDisplay(), let display else {
                connection.cancel()
                pause(2)
                continue
            }
            let stream = StreamSender(connection, display: display.displayID, options: options.stream)
            state.withLockUnchecked {
                $0.stream = stream
                if $0.isStopping { stream.finish(.stopped) }
            }
            let end = stream.run()
            state.withLockUnchecked { $0.stream = nil }
            lastConnected = .now
            switch end {
            case .lost(let reason):
                log("connection lost: \(reason)")
                pause(0.5)
            case .goodbye:
                log("the picture was closed on the iMac")
                stop()
            case .stopped:
                break
            }
        }
        removeDisplay()
    }

    /// Returns a connection that the iMac allowed.
    private func connect() -> NWConnection? {
        let findings = browser.findings
        guard let cables = findings.cables else { return nil }
        guard !cables.isEmpty else {
            report("no direct cable found, still looking")
            return nil
        }
        guard !findings.receivers.isEmpty else {
            report("no Lendlight Display found, still looking")
            return nil
        }
        // A refused one stays in the list, so it hides that nothing else is there. The log said why.
        let others = findings.receivers.filter { !refused.contains($0.id) }
        guard let receiver = others.first(where: { $0.state == Announcement.State.ready.rawValue }) else {
            if !others.isEmpty { report("the iMac is in use, waiting until it is free") }
            return nil
        }
        return connect(to: receiver)
    }

    private func connect(to receiver: FoundReceiver) -> NWConnection? {
        let queue = DispatchQueue(label: "dev.lendlight.sender.connection", qos: .userInteractive)
        let connection: NWConnection
        do {
            connection = try ReceiverConnection.open(to: receiver, on: queue)
            browser.connected(to: receiver, with: nil)
        } catch {
            switch error as? ReceiverConnection.Failure {
            case .refusedByMacOS(let problem): browser.connected(to: receiver, with: problem)
            case .failed(_, wasLetThrough: true): browser.connected(to: receiver, with: nil)
            default: break
            }
            report("cannot connect on \(receiver.interface.name) (\(error)), still trying")
            browser.failed(receiver)
            return nil
        }
        report("connected to \(connection.endpoint) on \(receiver.interface.name)")

        let wasClicked = mayAsk
        let approval = SenderApproval(connection, queue: queue, credentials: credentials,
                                      announcedID: options.loopback ? nil : receiver.id, mayAsk: wasClicked)
        // One click is one question, also when the cable is pulled meanwhile.
        mayAsk = false
        approval.onWaiting = { log("waiting for a click on Allow on the iMac") }
        state.withLockUnchecked {
            $0.approval = approval
            if $0.isStopping { approval.cancel() }
        }
        defer { state.withLockUnchecked { $0.approval = nil } }
        switch approval.run() {
        case .allowed(let peer):
            log("the iMac allowed this Mac")
            save { try $0.trust(peer) }
            return connection
        case .refused(let reason, let peer):
            log("refused: \(reason)")
            // An iMac in use announces when it is free again. After anything else, only a click helps.
            if reason != .busy { refused.insert(receiver.id) }
            if reason == .unknown, let peer, credentials.trusted.contains(peer.publicKey) {
                save { try $0.forget(peer.publicKey) }
            }
        case .unannounced:
            report("another computer answered than the announced iMac, still trying")
            // Nobody was asked, so the click still counts.
            mayAsk = wasClicked
            browser.failed(receiver)
        case .lost(let text):
            report("the connection ended before the iMac allowed it: \(text)")
            browser.failed(receiver)
        }
        return nil
    }

    private func save(_ change: (inout Credentials) throws -> Void) {
        do { try change(&credentials) } catch { log("cannot save the approved iMacs: \(error)") }
    }

    private func prepareDisplay() -> Bool {
        if display == nil {
            display = VirtualDisplay(name: "iMac", serial: Self.serial)
            guard let display else {
                log("macOS did not create the virtual display")
                return false
            }
            log("virtual display \(display.displayID) created")
        }
        if options.pattern, pattern == nil, let id = display?.displayID {
            // AppKit learns of a new display a little later than Core Graphics.
            for _ in 0 ..< 20 where pattern == nil {
                pattern = DispatchQueue.main.sync { PatternWindow(on: id) }
                if pattern == nil { pause(0.1) }
            }
            if pattern == nil { log("cannot show the pattern on display \(id)") }
        }
        return true
    }

    private func removeDisplay() {
        if let pattern { DispatchQueue.main.sync { pattern.close() } }
        pattern = nil
        guard let id = display?.displayID else { return }
        display = nil
        log(waitForDisplays(upTo: 10) { !isOnline(id) } ? "virtual display \(id) removed"
            : "virtual display \(id) is still there")
    }

    private func pause(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// Repeats nothing, so that a long search doesn't fill the log.
    private func report(_ status: String) {
        if status != lastStatus { log(status) }
        lastStatus = status
    }
}

/// Runs the sender until it is stopped, then ends the process.
func runSender(_ options: SenderRun.Options, credentials: Credentials) -> Never {
    guard mayCaptureScreen() else { exit(1) }
    let run = SenderRun(options, credentials: credentials)
    let stop = {
        run.stop()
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
    Thread.detachNewThread {
        run.run()
        exit(0)
    }
    withExtendedLifetime(signals) { app.run() }
    exit(1)
}
