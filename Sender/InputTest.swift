import AppKit
import CableCore
import os

/// Measures on both Macs whether the trackpad feels the same on the iMac. The iMac's app has to run with `--input-test` too.
/// It logs numbers of movements and scroll steps, and nothing about keys.
///
/// The user always gets back with Control-Option-Command-K, and without the iMac: each part has a time limit of its own.
final class InputTest: @unchecked Sendable {
    /// In seconds. The process ends then in any case, and macOS gives everything back.
    static let longest = 600

    private struct Part {
        let name, instruction: String
        /// It ends between these, as soon as there are enough movements.
        let seconds: ClosedRange<Int>
        var movements = 0
        var isMeasured = true
    }

    private static let parts = [
        Part(name: "slow strokes", instruction: "On the iMac, move the pointer slowly to and fro, with some slow circles. "
            + "Stay away from the edges.", seconds: 15 ... 40, movements: 1000),
        Part(name: "fast strokes", instruction: "On the iMac, move the pointer fast to and fro. Stay away from the edges.",
             seconds: 15 ... 40, movements: 1000),
        Part(name: "scrolling", instruction: "On the iMac, flick 20 times: in Safari, in the Finder and in a long list, and to the "
            + "end of a page.", seconds: 45 ... 45),
        Part(name: "video", instruction: "On the iMac, start a video with this trackpad and let it play.", seconds: 25 ... 25,
             isMeasured: false),
        Part(name: "strokes during the video", instruction: "On the iMac, move the pointer to and fro while the video plays.",
             seconds: 20 ... 60, movements: 2000),
    ]

    private struct State {
        var isReady = false, isControlling = false
        var end: InputControl.End?
        var tally = SentTally()
        var fine = FineMovement()
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let capture = InputCapture()
    @MainActor private lazy var panel = InstructionPanel()
    private var hasPassed = true

    func run() async -> Bool {
        guard !isAnotherCopyRunning else {
            log("FAIL: Lendlight is running. Quit it first")
            return false
        }
        guard await waitForPermission() else { return false }
        // A second copy that starts later would fight for the same connection.
        let watching = Task.detached {
            while !Task.isCancelled {
                if isAnotherCopyRunning {
                    log("FAIL: Lendlight was started during the test")
                    exit(1)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        defer { watching.cancel() }

        capture.use(await fineMovement())
        guard let sender = await connect() else { return false }
        await controlParts()
        capture.end()
        await MainActor.run { panel.close() }
        await withCheckedContinuation { done in sender.stop { done.resume() } }
        log("only you can tell: whether pages ran out and bounced at the end as on the MacBook, and whether the direction was right "
            + "with \"Natural scrolling\" set differently on the two Macs")
        log("RESULT: \(hasPassed ? "PASS on this Mac" : "not passed, see above"). The iMac's log has distance and evenness.")
        return hasPassed
    }

    private func check(_ isRight: Bool, _ text: String) {
        log("\(isRight ? "PASS" : "FAIL"): \(text)")
        hasPassed = hasPassed && isRight
    }

    private func waitForPermission() async -> Bool {
        guard !AXIsProcessTrusted() else { return true }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("Accessibility is not allowed for Lendlight. Allow it within 60 seconds in System Settings > Privacy & Security > Accessibility")
        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .seconds(1))
            if AXIsProcessTrusted() { return true }
        }
        log("NOT TESTED: Accessibility is still not allowed. Run this again after that")
        return false
    }

    private func show(_ text: String) async {
        log(text)
        await MainActor.run { panel.show(text) }
    }

    // MARK: Fine movement

    /// Which source to use for the rest of the test. This part only listens, and the pointer moves as always.
    private func fineMovement() async -> MovementSource {
        await show("In 3 seconds: on this Mac, move one finger as slowly as you can for 10 seconds. Stay away from the edges.")
        try? await Task.sleep(for: .seconds(3))
        await show("Move one finger as slowly as you can.")
        let thread = LoopThread(name: "dev.lendlight.sender.input-test"), readings = Readings()
        let tap = OSAllocatedUnfairLock<CaptureTap?>(uncheckedState: nil)
        thread.perform {
            let made = CaptureSystem.real.makeTap([.mouseMoved], true) { event, type in
                if type == .mouseMoved { readings.add(event) }
                return true
            }
            tap.withLockUnchecked { $0 = made }
        }
        try? await Task.sleep(for: .seconds(10))
        await withCheckedContinuation { done in
            thread.perform {
                tap.withLockUnchecked { $0 }?.remove()
                done.resume()
            }
        }
        thread.stop()

        log("the first readings: delta fields, change of place, fields 170 and 171")
        readings.first.forEach { log("  \($0)") }
        let fine = readings.fine
        fine.findings.forEach { log(Self.text($0)) }
        log("movements a second: \(Self.text(readings.rate.perSecond))")
        let best = fine.best
        check(best != nil, best.map { "\(Self.name($0)) has fractions of a point and adds up" }
            ?? "no source has fractions of a point and adds up, so pointing would be coarser than on this Mac")
        if best == .location {
            // The place doesn't change while the pointer is frozen.
            check(false, "only the change of place is fine, and it needs a pointer that isn't frozen. That is still to be built")
        }
        let source = best == .unaccelerated ? MovementSource.unaccelerated : InputDefaults.movement
        log("the rest of the test uses the \(Self.name(source))")
        return source
    }

    /// Used on the thread of its tap, and read after that.
    private final class Readings: @unchecked Sendable {
        private(set) var fine = FineMovement()
        private(set) var rate = EventRate()
        private(set) var first: [String] = []
        private var place: CGPoint?

        func add(_ event: CGEvent) {
            let deltas = MovementSource.deltas.movement(in: event), other = MovementSource.unaccelerated.movement(in: event)
            let location = event.location
            fine.add(deltas: deltas, unaccelerated: other, location: location)
            rate.add(at: DispatchTime.now().uptimeNanoseconds)
            if let place, first.count < 40 {
                first.append(String(format: "%.4f %.4f, %.4f %.4f, %.4f %.4f", deltas.dx, deltas.dy,
                                    location.x - place.x, location.y - place.y, other.dx, other.dy))
            }
            place = location
        }
    }

    private static func name(_ source: MovementSource) -> String {
        switch source {
        case .deltas: "delta fields"
        case .location: "change of place"
        case .unaccelerated: "fields 170 and 171"
        }
    }

    private static func text(_ finding: FineMovement.Finding) -> String {
        name(finding.source) + String(format: ": %d of %d readings with fractions, together %.2f %.2f points, the pointer went %.2f %.2f",
                                      finding.fractions, finding.readings, finding.sum.dx, finding.sum.dy,
                                      finding.travelled.dx, finding.travelled.dy)
    }

    private static func text(_ rate: Double?) -> String { rate.map { String(format: "%.0f", $0) } ?? "none" }

    // MARK: Controlling the iMac

    private func connect() async -> SenderRun? {
        await show("Looking for the iMac. Its app has to run with --input-test.")
        capture.onEvent = { [state] event in
            state.withLock {
                switch event {
                case .ready(let isReady): $0.isReady = isReady
                case .began: $0.isControlling = true
                case .ended(let reason):
                    $0.isControlling = false
                    $0.end = reason
                }
            }
        }
        capture.onSent = { [state] packet, time in state.withLock { $0.tally.sent(packet, at: time) } }
        capture.onPlayed = { [state] sequence, time in state.withLock { $0.tally.played(sequence, at: time) } }
        capture.onMovement = { [state] event in
            let deltas = MovementSource.deltas.movement(in: event), other = MovementSource.unaccelerated.movement(in: event)
            let location = event.location
            state.withLock { $0.fine.add(deltas: deltas, unaccelerated: other, location: location) }
        }
        let credentials: Credentials
        do { credentials = try .saved() } catch {
            log("FAIL: cannot read this Mac's key: \(error)")
            return nil
        }
        var options = SenderRun.Options()
        options.sharesInput = true
        options.startsPaused = true
        // Without the settings, so that the app later shows its picture or not as before.
        let sender = SenderRun(options, credentials: credentials, settings: nil)
        sender.onInput = { [capture] in capture.handle($0) }
        sender.start()
        guard await wait(upTo: 60, for: { $0.isReady }) else {
            log("FAIL: the iMac was not ready within 60 seconds")
            await withCheckedContinuation { done in sender.stop { done.resume() } }
            return nil
        }
        return sender
    }

    private func controlParts() async {
        for (index, part) in Self.parts.enumerated() {
            for second in (1 ... 5).reversed() {
                await MainActor.run {
                    panel.show("Next in \(second): \(part.instruction)\n\nControl-Option-Command-K brings you back and ends the test.")
                }
                try? await Task.sleep(for: .seconds(1))
            }
            log("part \(index + 1), \(part.name): \(part.instruction)")
            state.withLock {
                $0.end = nil
                $0.tally = SentTally()
                $0.fine = FineMovement()
            }
            await MainActor.run { panel.show("\(part.instruction)\n\nControl-Option-Command-K brings you back and ends the test.") }
            // The capture ends control itself, even if nothing else here goes on.
            capture.begin(edge: .right, position: 0.5, limit: TimeInterval(part.seconds.upperBound + 2), endsAtEdge: false)
            guard await wait(upTo: 2, for: { $0.isControlling || $0.end != nil }) else { return check(false, "control did not begin") }
            _ = await wait(upTo: part.seconds.lowerBound) { $0.end != nil }
            _ = await wait(upTo: part.seconds.upperBound - part.seconds.lowerBound) { [count = part.movements] in
                $0.end != nil || $0.tally.movements >= count
            }
            let end = state.withLock { $0.end }
            // The last answers are still on their way.
            try? await Task.sleep(for: .milliseconds(200))
            let (tally, fine) = state.withLock { ($0.tally, $0.fine) }
            capture.end()
            if part.isMeasured { report(tally, fine, of: part) }
            if let end {
                if end != .shortcut { check(false, "control ended by itself: \(end)") }
                hasPassed = false
                return log("the rest of the test was left out")
            }
            _ = await wait(upTo: 2) { !$0.isControlling }
        }
    }

    private func report(_ tally: SentTally, _ fine: FineMovement, of part: Part) {
        guard tally.count > 0 else { return check(false, "nothing was sent") }
        let report = tally.report
        log("\(tally.movements) movements and \(tally.count - tally.movements) scroll steps were sent")
        check(report.isComplete, "\(report.missing) missing, \(report.outOfOrder) out of order")
        if tally.movements < part.movements { log("NOTE: fewer than \(part.movements) movements") }
        let median = tally.answers.seconds(share: 0.5) ?? .infinity, most = tally.answers.seconds(share: 0.99) ?? .infinity
        check(median < FeelReport.mostDelay && most < FeelReport.mostDelay99,
              String(format: "answers after %.2f ms at the median, %.2f ms for 99%%", median * 1000, most * 1000))
        log(String(format: "of that, from the event to the network: %.2f ms at the median, %.2f ms for 99%%",
                   (tally.sending.seconds(share: 0.5) ?? 0) * 1000, (tally.sending.seconds(share: 0.99) ?? 0) * 1000))
        for finding in fine.findings where finding.source != .location {
            log("while the pointer is frozen, " + Self.name(finding.source)
                + String(format: ": %d of %d readings with fractions, together %.2f %.2f points",
                         finding.fractions, finding.readings, finding.sum.dx, finding.sum.dy))
        }
    }

    private func wait(upTo seconds: Int, for condition: @escaping @Sendable (State) -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if state.withLock({ condition($0) }) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return state.withLock { condition($0) }
    }
}

/// Tells the user on this Mac's screen what to do, because the log may be read elsewhere.
@MainActor
private final class InstructionPanel {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 170), styleMask: [.titled, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.title = "Lendlight input test"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        label.font = .preferredFont(forTextStyle: .title2)
        label.isSelectable = false
        label.frame = NSRect(x: 20, y: 20, width: 480, height: 130)
        panel.contentView?.addSubview(label)
        panel.center()
    }

    func show(_ text: String) {
        label.stringValue = text
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }
}
