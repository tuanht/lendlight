import AppKit
import CableCore
import os

/// The iMac's part of the Mac's `--input-test`. Every approved Mac may control the iMac until it ends, and nothing of that is
/// saved. It logs numbers of movements and scroll steps, and nothing about keys. Ends the process after the test, or after
/// 15 minutes. With `gestures`, it counts those instead, and waits a little longer than the Mac's test can take, from the moment when
/// the Mac connects.
func runInputTest(gestures: Bool) -> Never {
    let limit = (gestures ? 100 : 15) * 60
    // A closed remote login would otherwise end the process at the next line, before anything is let go.
    signal(SIGPIPE, SIG_IGN)
    guard !isAnotherCopyRunning else {
        log("FAIL: Lendlight Display is running. Quit it first")
        exit(1)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let credentials: Credentials
    do {
        credentials = try Credentials.saved().forOneRun(mayControl: true)
    } catch {
        log("FAIL: cannot read this iMac's key: \(error)")
        exit(1)
    }
    guard !credentials.trusted.all.isEmpty else {
        log("FAIL: no Mac is approved on this iMac. Connect the display once with the normal app")
        exit(1)
    }
    if !AXIsProcessTrusted() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("Accessibility is not allowed for Lendlight Display. Allow it in System Settings > Privacy & Security > Accessibility, "
            + "then start the test on the Mac")
    }
    let report: InputTestReport = gestures ? GestureReport() : PlayReport()
    let receiver = StreamReceiver(credentials: credentials, loopback: false, smallWindow: true, input: .test(report))
    // Of the present wait. The Mac can connect long after this start.
    let end = OSAllocatedUnfairLock(initialState: DispatchTime.now() + .seconds(limit))
    var isEnding = false, hasConnected = false
    let stop: (String, Bool) -> Void = { reason, hasPassed in
        guard !isEnding else { return }
        isEnding = true
        log(reason)
        receiver.stop()
        // What is held down is let go meanwhile.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(hasPassed ? 0 : 1) }
    }
    receiver.onChange = { status in
        DispatchQueue.main.async {
            if gestures, !hasConnected, status.connected != nil {
                hasConnected = true
                end.withLock { $0 = .now() + .seconds(limit) }
            }
            guard status.connected == nil, report.hasParts else { return }
            // It can come back after a short break.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard !receiver.isConnected else { return }
                let result = report.present
                stop("RESULT on this iMac: \(result.text)", result.hasPassed)
            }
        }
    }
    let signals = onStopSignals([SIGINT, SIGTERM, SIGHUP]) { stop("stopped", false) }
    let watching = Timer(timeInterval: 1, repeats: true) { _ in
        if isAnotherCopyRunning { stop("FAIL: Lendlight Display was started during the test", false) }
        if end.withLock({ $0 }) <= .now() { stop("FAIL: no end within \(limit / 60) minutes", false) }
    }
    RunLoop.main.add(watching, forMode: .common)
    // In case the main thread hangs.
    let last = DispatchSource.makeTimerSource(queue: .global())
    last.schedule(deadline: .now() + 5, repeating: 5)
    last.setEventHandler { if end.withLock({ $0 }) + 5 <= .now() { exit(1) } }
    last.resume()
    receiver.start()
    log("waiting for the Mac. Leave this iMac's own mouse alone during the test")
    withExtendedLifetime((signals, last)) { app.run() }
    exit(1)
}

protocol InputTestReport: InputRecorder {
    var hasParts: Bool { get }
    /// Without the part that runs.
    var present: InputTestResult { get }
}

/// Reports each time that the Mac took control for a test of gestures. The Mac knows which one it was.
final class GestureReport: InputTestReport, @unchecked Sendable {
    private let lock = NSLock()
    private var tally = GestureTally()
    private var count = 0
    private var result = InputTestResult(parts: 0), hasGestures = false

    var hasParts: Bool { lock.withLock { count > 0 } }
    var present: InputTestResult {
        lock.withLock {
            var present = result
            if !hasGestures { present.note(.notTested) }
            return present
        }
    }

    func began() { lock.withLock { tally = GestureTally() } }
    func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64) {}
    func drifted(_ drift: CGVector) {}
    func gestured(_ step: GestureStep, isPlayed: Bool) { lock.withLock { tally.add(step, isPlayed: isPlayed) } }

    func ended() {
        let (number, lines) = lock.withLock {
            count += 1
            hasGestures = hasGestures || !tally.isEmpty
            tally.lines.forEach { result.note($0.mark) }
            return (count, tally.lines)
        }
        // Not on the thread that plays.
        DispatchQueue.main.async { lines.forEach { log("control \(number): \($0.mark.rawValue): \($0.text)") } }
    }
}

/// Reports each part of the test, which is each time that the Mac took control.
final class PlayReport: InputTestReport, @unchecked Sendable {
    private let parts: [InputTestPart]
    private let lock = NSLock()
    private var tally = PlayedTally()
    private var count = 0
    private var result: InputTestResult

    init(parts: [InputTestPart] = InputTestPart.all) {
        self.parts = parts
        result = InputTestResult(parts: parts.count)
    }

    var hasParts: Bool { lock.withLock { count > 0 } }
    var present: InputTestResult { lock.withLock { result } }

    func began() { lock.withLock { tally = PlayedTally() } }
    func gestured(_ step: GestureStep, isPlayed: Bool) {}

    func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64) {
        lock.withLock { tally.played(packet, drift: drift, arrived: arrived, posted: posted) }
    }

    func drifted(_ drift: CGVector) {
        guard drift != .zero else { return }
        lock.withLock { tally.drifted(drift) }
    }

    func ended() {
        let (number, tally) = lock.withLock {
            count += 1
            return (count, self.tally)
        }
        // Not on the thread that plays.
        DispatchQueue.main.async { [self] in
            let lines = number <= parts.count
                ? tally.lines(for: parts[number - 1])
                : [InputTestLine(.notTested, "the Mac took control more often than the test has parts")]
            for line in lines { log("part \(number): \(line.mark.rawValue): \(line.text)") }
            lock.withLock { result.add(lines) }
        }
    }
}
