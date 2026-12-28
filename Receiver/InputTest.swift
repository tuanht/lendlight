import AppKit
import CableCore

/// The iMac's part of the Mac's `--input-test`. Every approved Mac may control the iMac until it ends, and nothing of that is
/// saved. It logs numbers of movements and scroll steps, and nothing about keys. Ends the process after the test, or after
/// 15 minutes.
func runInputTest() -> Never {
    let limit = 15 * 60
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
    let report = PlayReport()
    let receiver = StreamReceiver(credentials: credentials, loopback: false, smallWindow: true, input: .test(report))
    var isEnding = false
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
            guard status.connected == nil, report.hasParts else { return }
            // It can come back after a short break.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard !receiver.isConnected else { return }
                let hasPassed = report.hasPassed
                stop("RESULT: \(hasPassed ? "PASS on this iMac" : "not passed, see above")", hasPassed)
            }
        }
    }
    let signals = onStopSignals { stop("stopped", false) }
    let watching = Timer(timeInterval: 1, repeats: true) { _ in
        if isAnotherCopyRunning { stop("FAIL: Lendlight Display was started during the test", false) }
    }
    RunLoop.main.add(watching, forMode: .common)
    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(limit)) { stop("FAIL: no end within \(limit / 60) minutes", false) }
    // In case the main thread hangs.
    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(limit + 5)) { exit(1) }
    receiver.start()
    log("waiting for the Mac. Leave this iMac's own mouse alone during the test")
    withExtendedLifetime(signals) { app.run() }
    exit(1)
}

/// One report for each time that the Mac took control.
private final class PlayReport: InputRecorder, @unchecked Sendable {
    private let lock = NSLock()
    private var tally = PlayedTally()
    private var parts = 0, isRight = true

    var hasParts: Bool { lock.withLock { parts > 0 } }
    var hasPassed: Bool { lock.withLock { parts > 0 && isRight } }

    func began() { lock.withLock { tally = PlayedTally() } }

    func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64) {
        lock.withLock { tally.played(packet, drift: drift, arrived: arrived, posted: posted) }
    }

    func drifted(_ drift: CGVector) {
        guard drift != .zero else { return }
        lock.withLock { tally.drifted(drift) }
    }

    func ended() {
        let (part, tally) = lock.withLock {
            parts += 1
            return (parts, self.tally)
        }
        // Not on the thread that plays.
        DispatchQueue.main.async { self.log(part, tally) }
    }

    private func log(_ part: Int, _ tally: PlayedTally) {
        func check(_ isRight: Bool, _ text: String) {
            CableCore.log("part \(part): \(isRight ? "PASS" : "FAIL"): \(text)")
            lock.withLock { self.isRight = self.isRight && isRight }
        }
        func text(_ rate: EventRate) -> String { rate.perSecond.map { String(format: "%.0f a second", $0) } ?? "no rate" }
        let report = tally.report
        CableCore.log("part \(part): \(tally.movements) movements, \(text(tally.movementRate)), and "
            + "\(tally.count - tally.movements) scroll steps, \(text(tally.scrollRate))")
        guard tally.count > 0 else { return }
        check(report.isComplete, "\(report.missing) missing, \(report.outOfOrder) out of order")
        check(report.distanceError < FeelReport.mostDistance,
              String(format: "the pointer was at most %.2f points away from where the Mac sent it", report.distanceError))
        check(report.unevenness99 < FeelReport.mostUnevenness,
              String(format: "for 99%%, the time between two differs by at most %.2f ms", report.unevenness99 * 1000))
        CableCore.log(String(format: "part %d: from the arrival until it was played: %.2f ms at the median, %.2f ms for 99%%", part,
                             (tally.playing.seconds(share: 0.5) ?? 0) * 1000, (tally.playing.seconds(share: 0.99) ?? 0) * 1000))
    }
}
