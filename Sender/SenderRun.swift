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
        var stream: StreamSender?
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    // Only used on the thread of `run`.
    private var display: VirtualDisplay?
    private var pattern: PatternWindow?
    private var lastStatus = ""

    init(_ options: Options) {
        self.options = options
    }

    /// Lets `run` return, from any thread.
    func stop() {
        state.withLockUnchecked {
            $0.isStopping = true
            $0.stream?.finish(.stopped)
        }
    }

    private var isStopping: Bool { state.withLockUnchecked { $0.isStopping } }

    /// Returns after `stop`, or when the user closed the picture on the iMac. The virtual display is gone then.
    func run() {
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

    private func connect() -> NWConnection? {
        guard let cable = Cable.find(loopback: options.loopback) else {
            report("no direct cable found, still looking")
            return nil
        }
        let receiver = options.loopback ? .hostPort(host: "fe80::1%lo0", port: Cable.loopbackPort) : findReceiver(on: cable)
        guard let receiver else {
            report("no Lendlight Display found on \(cable.name), still looking")
            return nil
        }
        let connection = NWConnection(to: receiver, using: cable.parameters)
        let isDone = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .waiting: isDone.signal()
            default: break
            }
        }
        connection.start(queue: DispatchQueue(label: "dev.lendlight.sender.connection", qos: .userInteractive))
        _ = isDone.wait(timeout: .now() + 3)
        guard connection.state == .ready, cable.carries(connection) else {
            report("cannot connect to \(receiver) on \(cable.name) (\(connection.state)), still trying")
            connection.cancel()
            return nil
        }
        log("connected to \(receiver) on \(cable.name)")
        return connection
    }

    private func findReceiver(on cable: Cable) -> NWEndpoint? {
        let browser = NWBrowser(for: .bonjour(type: Cable.serviceType, domain: nil), using: cable.parameters)
        let found = OSAllocatedUnfairLock<NWEndpoint?>(initialState: nil)
        let isDone = DispatchSemaphore(value: 0)
        browser.browseResultsChangedHandler = { results, _ in
            guard let first = results.first else { return }
            found.withLock { $0 = first.endpoint }
            isDone.signal()
        }
        browser.start(queue: DispatchQueue(label: "dev.lendlight.sender.browser"))
        defer { browser.cancel() }
        _ = isDone.wait(timeout: .now() + 3)
        return found.withLock { $0 }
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
func runSender(_ options: SenderRun.Options) -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    guard mayCaptureScreen() else { exit(1) }
    let run = SenderRun(options)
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
