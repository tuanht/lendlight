import AppKit
import Carbon.HIToolbox
import CableCore
import os

/// Measures on both Macs whether the trackpad feels the same on the iMac. The iMac's app has to run with `--input-test` too.
/// It logs numbers of movements and scroll steps, and nothing about keys.
///
/// The user always gets back with Control-Option-Command-K, and without the iMac: each part has a time limit of its own.
final class InputTest: @unchecked Sendable {
    /// In seconds. The process ends then in any case.
    static let longest = 600

    struct Part {
        let part: InputTestPart
        let instruction: String
        /// It ends between these, as soon as there are enough movements.
        let seconds: ClosedRange<Int>
    }

    /// What a test of this test puts in the place of the real thing.
    struct Setup {
        var system = CaptureSystem.real
        var options = SenderRun.Options()
        var credentials: () throws -> Credentials = Credentials.saved
        /// macOS hides all keys from a tap while a password is typed, and so the shortcut too.
        var isSecureInputOn: () -> Bool = { IsSecureEventInputEnabled() }
        var parts = InputTest.parts
        /// The slow movement goes on until there is enough of it.
        var fineSeconds = 10 ... 40
        var countdown = 5
        var gestures = GestureLimits()
        /// Stands in for the user, who answers with the number of a button.
        var ask: ((String, [String]) async -> Int)?
    }

    /// In the order of `InputTestPart.all`.
    static let parts = zip(InputTestPart.all, [
        ("On the iMac, move the pointer slowly to and fro, with some slow circles. Stay away from the edges.", 15 ... 40),
        ("On the iMac, move the pointer fast to and fro. Stay away from the edges.", 15 ... 40),
        ("On the iMac, flick 20 times: in Safari, in the Finder and in a long list, and to the end of a page.", 45 ... 45),
        ("On the iMac, start a video with this trackpad and let it play.", 25 ... 25),
        ("On the iMac, move the pointer to and fro while the video plays.", 20 ... 60),
    ]).map { Part(part: $0, instruction: $1.0, seconds: $1.1) }

    struct State {
        var isReady = false, isControlling = false, iMacTakesGestures = false
        var end: InputControl.End?
        /// Of the last part, once it is over.
        var fine = FineMovement()
    }

    let setup: Setup
    /// Only these, which have a test of their own. Nil for the five parts.
    private let gestures: [GestureKind]?
    let state = OSAllocatedUnfairLock(initialState: State())
    let capture: InputCapture
    let gestureLog = GestureLog()
    /// The numbers of a part have a queue of their own, so that the thread of the tap waits for nobody.
    private let numbers = DispatchQueue(label: "dev.lendlight.sender.input-test.numbers", qos: .userInitiated)
    private var tally = SentTally()
    /// Only used on the thread of the tap.
    private var fine = FineMovement()
    @MainActor lazy var panel = InstructionPanel()
    var result: InputTestResult

    init(_ setup: Setup = Setup(), gestures: [GestureKind]? = nil) {
        self.setup = setup
        self.gestures = gestures
        capture = InputCapture(system: setup.system)
        result = InputTestResult(parts: gestures?.count ?? setup.parts.count)
    }

    /// Gives this Mac its keyboard, trackpad and pointer back at once. The process has to end after it.
    func giveBack() {
        // In case macOS doesn't answer. The end of the process gives them back too.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { _exit(1) }
        capture.close()
    }

    private func leave(_ reason: String) -> Never {
        giveBack()
        log(reason)
        exit(1)
    }

    func run() async -> Bool {
        // A closed remote login would otherwise end the process at the next line, with the pointer still frozen.
        signal(SIGPIPE, SIG_IGN)
        let signals = onStopSignals([SIGINT, SIGTERM, SIGHUP], on: .global(qos: .userInteractive)) { self.leave("stopped") }
        defer { signals.forEach { $0.cancel() } }
        guard !isAnotherCopyRunning else {
            log("FAIL: Lendlight is running. Quit it first")
            return false
        }
        guard await waitForPermission() else { return false }
        // A second copy that starts later would fight for the same connection.
        let watching = Task.detached {
            while !Task.isCancelled {
                if isAnotherCopyRunning { self.leave("FAIL: Lendlight was started during the test") }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        defer { watching.cancel() }

        if gestures == nil { capture.use(await fineMovement()) }
        guard let sender = await connect() else { return false }
        if let gestures {
            await MainActor.run { panel.makeRoom() }
            await gestureParts(gestures)
        } else {
            await controlParts()
        }
        capture.end()
        await MainActor.run { panel.close() }
        await withCheckedContinuation { done in sender.stop { done.resume() } }
        guard gestures == nil else {
            log("RESULT on this Mac: \(result.text)")
            return result.hasPassed
        }
        log("only you can tell: whether pages ran out and bounced at the end as on the MacBook, and whether the direction was right "
            + "with \"Natural scrolling\" set differently on the two Macs")
        log("RESULT on this Mac: \(result.text). The iMac's log has distance and evenness.")
        return result.hasPassed
    }

    func note(_ mark: InputTestLine.Mark, _ text: String) {
        log("\(mark.rawValue): \(text)")
        result.note(mark)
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
        await show("In 3 seconds: on this Mac, move one finger slowly, to and fro, until this window says something else. "
            + "Stay away from the edges.")
        try? await Task.sleep(for: .seconds(min(3, setup.countdown)))
        await show("Move one finger slowly, to and fro.")
        let thread = LoopThread(name: "dev.lendlight.sender.input-test"), readings = Readings()
        let tap = OSAllocatedUnfairLock<CaptureTap?>(uncheckedState: nil)
        thread.perform { [setup] in
            let made = setup.system.makeTap([.mouseMoved], true) { event, type in
                if type == .mouseMoved { readings.add(event) }
                return true
            }
            tap.withLockUnchecked { $0 = made }
        }
        try? await Task.sleep(for: .seconds(setup.fineSeconds.lowerBound))
        func hasEnough() async -> Bool {
            await withCheckedContinuation { answer in thread.perform { answer.resume(returning: readings.fine.hasEnough) } }
        }
        for _ in setup.fineSeconds.dropFirst() {
            if await hasEnough() { break }
            try? await Task.sleep(for: .seconds(1))
        }
        await show((await hasEnough() ? "That is enough." : "The time is up.") + " The next part comes soon.")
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
        if !fine.hasEnough {
            note(.notTested, "too little movement in \(setup.fineSeconds.upperBound) seconds to tell how fine it is")
        } else if let best {
            note(.pass, "the \(Self.name(best)) have fractions of a point and add up")
        } else if fine.isOnlyPlaceFine {
            note(.fail, "only the change of place is fine and adds up, and the pointer's place stands still while this Mac controls "
                + "the iMac. So neither the delta fields nor the fields 170 and 171 can be used as they are")
        } else {
            note(.fail, "neither the delta fields nor the fields 170 and 171 have fractions of a point and add up, so pointing would be coarser than on this Mac")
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
        func ways(_ values: [Double]) -> String { values.map { String(format: "%.2f", $0) }.joined(separator: " ") }
        return name(finding.source) + ": \(finding.fractions) of \(finding.readings) readings with fractions, "
            + String(format: "at most %.2f points from the pointer. ", finding.mostApart)
            + "Strokes to the right, left, down and up: \(ways(finding.ways)), the pointer \(ways(finding.pointerWays))"
    }

    private static func text(_ rate: Double?) -> String { rate.map { String(format: "%.0f", $0) } ?? "none" }

    // MARK: Controlling the iMac

    private func connect() async -> SenderRun? {
        await show("Looking for the iMac. Its app has to run with --input-test\(gestures == nil ? "" : " gestures").")
        capture.onEvent = { [self] event in
            if case .began = event { fine = FineMovement() }
            if case .ended = event { gestureLog.controlEnded() }
            // A copy, because `fine` belongs to this thread.
            let fine = fine
            state.withLock {
                switch event {
                case .ready(let isReady): $0.isReady = isReady
                case .failed: $0.isReady = false
                case .edge: break
                case .began: $0.isControlling = true
                case .ended(let reason):
                    $0.isControlling = false
                    $0.end = reason
                    $0.fine = fine
                }
            }
        }
        capture.onSent = { [self] packet, time in numbers.async { self.tally.sent(packet, at: time) } }
        capture.onPlayed = { [self] sequence, time in numbers.async { self.tally.played(sequence, at: time) } }
        capture.onMovement = { [self] event in
            fine.add(deltas: MovementSource.deltas.movement(in: event), unaccelerated: MovementSource.unaccelerated.movement(in: event),
                     location: event.location)
        }
        capture.onGesture = { [gestureLog] event, step, passes in gestureLog.add(event, step, passes: passes) }
        let credentials: Credentials
        do { credentials = try setup.credentials() } catch {
            log("FAIL: cannot read this Mac's key: \(error)")
            return nil
        }
        var options = setup.options
        options.sharesInput = true
        options.startsPaused = true
        // Without the settings, so that the app later shows its picture or not as before.
        let sender = SenderRun(options, credentials: credentials, settings: nil)
        sender.onInput = { [capture, state] link in
            if case .answer(.ready, let channel) = link { state.withLock { $0.iMacTakesGestures = channel.takesGestures } }
            capture.handle(link)
        }
        sender.start()
        guard await wait(upTo: 60, for: { $0.isReady }) else {
            log("FAIL: the iMac was not ready within 60 seconds")
            await withCheckedContinuation { done in sender.stop { done.resume() } }
            return nil
        }
        return sender
    }

    private func controlParts() async {
        for (index, part) in setup.parts.enumerated() {
            let way = "\(part.instruction)\n\nControl-Option-Command-K brings you back and ends the test."
            for second in (0 ..< setup.countdown).reversed() {
                await MainActor.run { panel.show("Next in \(second + 1): \(way)") }
                try? await Task.sleep(for: .seconds(1))
            }
            guard await waitForSecureInput() else { return }
            log("part \(index + 1), \(part.part.name): \(part.instruction)")
            state.withLock { $0.end = nil }
            numbers.sync { tally = SentTally() }
            await MainActor.run { panel.show(way) }
            // The capture ends control itself, even if nothing else here goes on.
            capture.begin(edge: .right, position: 0.5, limit: TimeInterval(part.seconds.upperBound + 2), endsAtEdge: false)
            guard await wait(upTo: 2, for: { $0.isControlling || $0.end != nil }) else { return note(.fail, "control did not begin") }
            _ = await wait(upTo: Double(part.seconds.lowerBound)) { $0.end != nil }
            _ = await wait(upTo: Double(part.seconds.upperBound - part.seconds.lowerBound)) { [self] in
                $0.end != nil || numbers.sync { tally.movements } >= part.part.movements
            }
            // First the end, then the numbers. A finger that still moves would otherwise leave a packet without its answer.
            capture.end()
            guard await wait(upTo: 2, for: { !$0.isControlling }) else { return note(.fail, "control did not end") }
            try? await Task.sleep(for: .milliseconds(200))
            let lines = numbers.sync { tally }.lines(for: part.part)
            for line in lines { log("part \(index + 1): \(line.mark.rawValue): \(line.text)") }
            let (end, fine) = state.withLock { ($0.end, $0.fine) }
            if part.part.isMeasured { report(fine) }
            guard end == .app else {
                // The part isn't complete, but a FAIL in it counts.
                lines.forEach { result.note($0.mark) }
                if let end, end != .shortcut { note(.fail, "control ended by itself: \(CaptureReport.Cause(end).rawValue)") }
                return log("the rest of the test was left out")
            }
            result.add(lines)
        }
    }

    func waitForSecureInput() async -> Bool {
        guard setup.isSecureInputOn() else { return true }
        await show("A password field is active on this Mac, so Control-Option-Command-K would not work. "
            + "Click somewhere else or close it within 60 seconds.")
        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .seconds(1))
            if !setup.isSecureInputOn() { return true }
        }
        note(.notTested, "a password field stayed active, so the rest of the test was left out")
        return false
    }

    private func report(_ fine: FineMovement) {
        for finding in fine.findings where finding.source != .location {
            log("while the pointer is frozen, " + Self.name(finding.source)
                + String(format: ": %d of %d readings with fractions, together %.2f %.2f points",
                         finding.fractions, finding.readings, finding.sum.dx, finding.sum.dy))
        }
    }

    func wait(upTo seconds: Double, for condition: @escaping @Sendable (State) -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            // On a copy, so that nobody waits for the condition.
            if condition(state.withLock { $0 }) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition(state.withLock { $0 })
    }
}

/// Tells the user on this Mac's screen what to do, because the log may be read elsewhere.
@MainActor
final class InstructionPanel {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private let buttons = NSStackView()
    private var answer: ((Int) -> Void)?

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
        buttons.isHidden = true
        buttons.spacing = 12
        buttons.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(buttons)
        if let content = panel.contentView {
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20).isActive = true
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16).isActive = true
        }
        panel.center()
    }

    /// Makes room for buttons. Before the first `show`.
    func makeRoom() {
        panel.setContentSize(NSSize(width: 520, height: 300))
        label.frame = NSRect(x: 20, y: 60, width: 480, height: 220)
        panel.center()
    }

    /// Waits for a click on one of `answers`, and gives its number.
    func ask(_ text: String, _ answers: [String]) async -> Int {
        buttons.setViews(answers.enumerated().map { index, title in
            let button = NSButton(title: title, target: self, action: #selector(clicked))
            button.tag = index
            return button
        }, in: .trailing)
        show(text)
        buttons.isHidden = false
        defer { buttons.isHidden = true }
        return await withCheckedContinuation { continuation in answer = { continuation.resume(returning: $0) } }
    }

    @objc private func clicked(_ button: NSButton) {
        answer?(button.tag)
        answer = nil
    }

    func show(_ text: String) {
        label.stringValue = text
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }
}
