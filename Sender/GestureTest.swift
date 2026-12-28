import AppKit
import CableCore

/// `--input-test gestures`: which gestures the iMac can follow while this Mac leaves them alone. It tests every kind, whatever
/// `InputDefaults` says, and asks the user what only they can see. Only they can start each part.
extension InputTest {
    /// In seconds, like `longest`. The iMac doesn't know the kinds, and waits longer than for all of them.
    static func longest(forGestures kinds: [GestureKind]) -> Int { (5 + 15 * kinds.count) * 60 }

    struct GestureLimits {
        var tries = 50, cuts = 20
        /// In seconds.
        var trying = 90, repeating = 240, waiting = 20
        /// After control ended in the middle, for the iMac to settle and the fingers to leave the trackpad.
        var pause = 2.0
    }

    func gestureParts(_ kinds: [GestureKind]) async {
        if let trouble = InputTestLine.trouble(iMacTakesGestures: state.withLock({ $0.iMacTakesGestures })) {
            return note(trouble.mark, trouble.text)
        }
        var findings: [GestureFinding] = [], isDockDisturbed = false
        for kind in kinds {
            guard !(isDockDisturbed && kind.isForDock) else {
                note(.notTested, "\(kind.name): left out, because this Mac's own gestures don't work any more")
                continue
            }
            let answer = await choose("Next: \(kind.name).\n\n\(Self.instruction(kind))\n\nControl-Option-Command-K brings you back to the "
                + "questions.", ["Start", "Leave Out", "End Test"])
            guard answer < 2 else {
                note(.notTested, "the test was ended before the others")
                break
            }
            guard answer == 0 else {
                note(.notTested, "\(kind.name): left out")
                continue
            }
            // What one swipe needs for the Dock, the others will need too.
            let finding = await test(kind, endsHere: findings.contains { $0.endsHere })
            findings.append(finding)
            log("\(finding.line.mark.rawValue): \(finding.line.text)")
            result.add([finding.line])
            // After each one, in case the test doesn't come to its end.
            for line in GestureFinding.settings(findings) { log("for InputDefaults so far, \(line)") }
            if finding.ownWorks == false {
                isDockDisturbed = true
                _ = await choose("To get this MacBook's own gestures back, log out and in again after the test. Until then, this test leaves "
                    + "out the swipes between spaces and the like.", ["OK"])
            }
        }
    }

    private func test(_ kind: GestureKind, endsHere: Bool) async -> GestureFinding {
        var finding = await firstTry(kind, endsHere: endsHere && kind.isForDock)
        if kind.isForDock, finding.ownWorks == false, !finding.endsHere {
            let answer = await choose("Lendlight can leave the last event of each swipe to this MacBook, without its movement. That may also bring "
                + "its own gestures back. Try the \(kind.name) that way?", ["Start", "Leave Out"])
            if answer == 0 { finding = finding.triedAgain(await firstTry(kind, endsHere: true)) }
            log("NOTE: \(kind.name): this Mac's own gestures stopped when it got nothing of a swipe. With the last event, "
                + (finding.endsHere ? finding.ownWorks == true ? "they work" : "they don't work either, or there was no answer" : "it was not tried"))
        }
        // Before the many tries, which would only make it worse.
        guard finding.isSeen == true, finding.macReacts != true, !kind.isForDock || finding.ownWorks == true else { return finding }
        finding.follows = await question(kind == .smartMagnify ? "Did the iMac zoom in and out again at each double tap?"
            : "Did the iMac FOLLOW your fingers, stop with them, turn back with them, and settle when you lifted them? Also say Yes if it went "
                + "the wrong way.")
        if finding.follows == true, kind != .smartMagnify {
            finding.isRightWay = await question("Did it go the same way as on this MacBook?")
        }
        let isComplete = finding.follows == true ? await repeats(kind, &finding) : true
        if isComplete, kind.hasShortcut, finding.hasFailed { await testShortcut(kind, &finding) }
        finding.ownWorks = await question(Self.ownQuestion)
        return finding
    }

    /// A short one, and what this Mac did. For the kinds that the Dock reacts to, also whether it still does so by itself.
    private func firstTry(_ kind: GestureKind, endsHere: Bool) async -> GestureFinding {
        var finding = GestureFinding(kind: kind)
        finding.endsHere = endsHere
        // All of them, as in the app later, so that two that get in each other's way are found.
        capture.use(GestureSharing(steps: Set(GestureKind.allCases), endsHere: endsHere ? Set(GestureKind.allCases) : []))
        guard await control(kind, Self.instruction(kind), upTo: setup.gestures.trying, until: { _ in false }) != nil else { return finding }
        gestureLog.texts.forEach { log("  \($0)") }
        let tally = gestureLog.tally
        finding.add(tally)
        if tally.tries(of: kind) > 0 {
            finding.isSeen = true
        } else if await question("Lendlight saw no \(kind.name). Did you make one?") == true {
            finding.isSeen = false
        }
        guard finding.isSeen == true else { return finding }
        finding.macReacts = await question("Did THIS MACBOOK react to a \(kind.name) itself? For example, its own page or desktop moved.")
        if kind.isForDock { finding.ownWorks = await question(Self.ownQuestion) }
        return finding
    }

    /// Returns false when a part could not go on.
    private func repeats(_ kind: GestureKind, _ finding: inout GestureFinding) async -> Bool {
        let tries = setup.gestures.tries
        guard await control(kind, "\(tries) times on the iMac: \(kind.name). Quickly and slowly, and some of them only halfway and back.",
                            upTo: setup.gestures.repeating, until: { $0.tries(of: kind) >= tries }) != nil else { return false }
        finding.add(gestureLog.tally)
        let done = gestureLog.tally.tries(of: kind)
        if done < tries { log("NOTE: only \(done) of \(tries) tries") }
        let isStuck = await question(Self.stuckQuestion)
        // Fewer tries can show that it does, but not that it doesn't.
        finding.getsStuck = isStuck == false && done < tries ? nil : isStuck
        guard finding.getsStuck != true, kind != .smartMagnify else { return true }

        // Control ends in the middle, as with the shortcut or without the cable.
        var cuts = GestureCuts(setup.gestures.cuts)
        while !cuts.isOver {
            let text = "\(cuts.count + 1) of \(cuts.wanted): begin a slow \(kind.name) on the iMac, and keep your fingers down until "
                + "this window says that you can lift them."
            guard let wasDone = await control(kind, text, upTo: setup.gestures.waiting,
                                              until: { $0.isInTheMiddle(of: kind, after: 5) }) else { return false }
            guard wasDone else { break }
            finding.add(gestureLog.tallyAtEnd)
            let counts = cuts.add(gestureLog.tallyAtEnd, of: kind)
            if !counts { log("NOTE: this one was over before control ended, so it does not count") }
            await MainActor.run { panel.show(counts ? "Lift your fingers." : "That was too short. Keep your fingers down longer.") }
            try? await Task.sleep(for: .seconds(setup.gestures.pause))
        }
        guard cuts.count > 0 else { return true }
        let isStuckNow = await question("Control ended \(cuts.count) times in the middle. \(Self.stuckQuestion)")
        finding.getsStuckAtTheEnd = isStuckNow == false && !cuts.isComplete ? nil : isStuckNow
        if !cuts.isComplete { log("NOTE: control ended only \(cuts.count) of \(cuts.wanted) times in the middle") }
        return true
    }

    private func testShortcut(_ kind: GestureKind, _ finding: inout GestureFinding) async {
        let answer = await choose("The iMac could get Control and an arrow key for each \(kind.name) instead, when you lift your fingers. Try that?",
                                  ["Start", "Leave Out"])
        guard answer == 0 else { return }
        capture.use(GestureSharing(steps: [], shortcuts: [kind], endsHere: finding.endsHere ? [kind] : []))
        guard await control(kind, "On the iMac, 10 times: \(kind.name), in both directions.", upTo: setup.gestures.trying,
                            until: { $0.tries(of: kind) >= 10 }) != nil else { return }
        finding.shortcutRunsOnce = await question("Did the iMac react ONCE to each of them, when you lifted your fingers? Also say Yes if it "
            + "went the wrong way.")
        finding.isShortcutRightWay = await question("Did it go the same way as on this MacBook?")
    }

    /// One time of control, until `isDone`, the shortcut or the limit. Returns whether `isDone` ended it, and nil
    /// when it didn't begin or end as it should.
    private func control(_ kind: GestureKind, _ text: String, upTo seconds: Int,
                         until isDone: @escaping @Sendable (GestureTally) -> Bool) async -> Bool? {
        guard await waitForSecureInput() else { return nil }
        log("\(kind.name): \(text)")
        state.withLock { $0.end = nil }
        gestureLog.start()
        let way = "\(text)\n\nControl-Option-Command-K brings you back."
        await MainActor.run { panel.show(way) }
        // The capture ends control itself, even if nothing else here goes on.
        capture.begin(edge: .right, position: 0.5, limit: TimeInterval(seconds + 2), endsAtEdge: false)
        guard await wait(upTo: 2, for: { $0.isControlling || $0.end != nil }) else {
            note(.fail, "control did not begin")
            return nil
        }
        var shown = 0, wasDone = false
        for _ in 0 ..< seconds * 10 {
            let hasEnded = await wait(upTo: 0.1) { [gestureLog] in $0.end != nil || isDone(gestureLog.tally) }
            guard !hasEnded else {
                wasDone = state.withLock { $0.end == nil }
                break
            }
            let tries = gestureLog.tally.tries(of: kind)
            if tries != shown {
                shown = tries
                await MainActor.run { panel.show("\(way)\n\nSo far: \(tries)") }
            }
        }
        capture.end()
        guard await wait(upTo: 2, for: { !$0.isControlling }) else {
            note(.fail, "control did not end")
            return nil
        }
        gestureLog.tally.notes.forEach { log("\($0.mark.rawValue): \($0.text)") }
        let end = state.withLock { $0.end }
        guard end == .app || end == .shortcut || end == .timeLimit else {
            note(.fail, "control ended by itself: \(end.map { CaptureReport.Cause($0).rawValue } ?? "for no reason")")
            return nil
        }
        return wasDone
    }

    /// Nil when the user can't tell.
    private func question(_ text: String) async -> Bool? {
        let answer = await choose(text, ["Yes", "No", "Can't Tell"])
        return answer == 0 ? true : answer == 1 ? false : nil
    }

    private func choose(_ text: String, _ answers: [String]) async -> Int {
        let answer = if let ask = setup.ask { await ask(text, answers) } else { await panel.ask(text, answers) }
        log("\(text.replacingOccurrences(of: "\n\n", with: " ")) \(answers[answer])")
        return answer
    }

    private static let ownQuestion = "Do this MacBook's OWN gestures still work? Try here: a pinch, a swipe between spaces, and Mission Control."
    private static let stuckQuestion = "Did anything on the iMac get stuck, such as a desktop between two spaces?"

    private static func instruction(_ kind: GestureKind) -> String {
        let text = switch kind {
        case .magnify: "pinch in Safari, Preview, Photos and Maps: in and out, stop halfway, and turn back."
        case .smartMagnify: "double-tap with two fingers on a text in Safari, a few times."
        case .rotate: "open a picture in Preview and turn it with two fingers, both ways."
        case .spread: "spread your thumb and three fingers to show the desktop, and pinch them for the apps. Stop halfway, and turn back."
        case .swipeUpDown: "swipe up for Mission Control and down for the windows of an app. Stop halfway, and turn back."
        case .swipeSideways: "swipe between spaces and full-screen apps, to both sides. Stop halfway, and turn back."
        }
        return "On the iMac, " + text
    }
}

/// What the tap saw of gestures during one time of control. The tap's thread adds to it.
final class GestureLog: @unchecked Sendable {
    /// Enough to see which fields macOS fills, for each sort of event.
    private static let mostTexts = 6

    private let lock = NSLock()
    private var counted = GestureTally(), atEnd = GestureTally(), passed = 0
    private var seen: [String: (first: [String], count: Int)] = [:]

    var tally: GestureTally { lock.withLock { counted } }
    /// From the moment when control ended. The fingers go on after it.
    var tallyAtEnd: GestureTally { lock.withLock { atEnd } }

    func controlEnded() { lock.withLock { atEnd = counted } }

    /// How often each sort of event came, with the first ones.
    var texts: [String] {
        lock.withLock {
            seen.sorted { $0.key < $1.key }.flatMap { ["\($0.key): \($0.value.count) events"] + $0.value.first.map { "  \($0)" } }
                + ["\(passed) of them were left to this Mac"]
        }
    }

    func start() {
        lock.withLock {
            counted = GestureTally()
            atEnd = GestureTally()
            passed = 0
            seen = [:]
        }
    }

    func add(_ event: CGEvent, _ step: GestureStep?, passes: Bool) {
        let sort = step.map { "\($0.kind) \($0.phase)" } ?? "not readable, type \(event.type.rawValue), 110 = \(GestureEvent.kind(of: event))"
        lock.withLock {
            var present = seen[sort] ?? ([], 0)
            if present.first.count < Self.mostTexts { present.first.append(GestureEvent.text(event)) }
            present.count += 1
            seen[sort] = present
            if passes { passed += 1 } else if let step { counted.add(step) }
        }
    }
}
