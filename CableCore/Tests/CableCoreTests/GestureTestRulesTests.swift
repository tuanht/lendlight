import CableCore
import XCTest

/// What `--input-test gestures` works out from its numbers and the user's answers.
final class GestureTestRulesTests: XCTestCase {
    private func step(_ kind: GestureKind, _ phase: GesturePhase, _ amount: Double = 0) -> GestureStep {
        GestureStep(kind: kind, phase: phase, amount: amount, velocityX: 0, velocityY: 0)
    }

    // MARK: Counting

    func testTriesAreGesturesThatAreOver() {
        var tally = GestureTally()
        for _ in 0 ..< 3 { [step(.magnify, .began), step(.magnify, .changed, 0.1), step(.magnify, .ended)].forEach { tally.add($0) } }
        tally.add(step(.smartMagnify, .none))
        [step(.magnify, .began), step(.magnify, .cancelled), step(.magnify, .began)].forEach { tally.add($0) }
        XCTAssertEqual(tally.tries(of: .magnify), 4)
        XCTAssertEqual(tally.tries(of: .smartMagnify), 1)
        XCTAssertEqual(tally.tries(of: .rotate), 0)
        XCTAssertTrue(tally.isInTheMiddle(of: .magnify, after: 0))
        XCTAssertFalse(tally.isInTheMiddle(of: .magnify, after: 1), "only begun")
        tally.add(step(.magnify, .changed, 0.1))
        XCTAssertTrue(tally.isInTheMiddle(of: .magnify, after: 1))
        tally.add(step(.magnify, .ended))
        XCTAssertFalse(tally.isInTheMiddle(of: .magnify, after: 0))
    }

    func testWhatTheIMacSays() {
        var tally = GestureTally()
        XCTAssertTrue(tally.isEmpty)
        XCTAssertEqual(tally.lines.map(\.mark), [.note], "a swipe can also arrive as keys")
        [step(.swipeSideways, .began), step(.swipeSideways, .changed, -0.25), step(.swipeSideways, .changed, 0.5),
         step(.swipeSideways, .ended, 0.5)].forEach { tally.add($0) }
        XCTAssertEqual(tally.lines, [
            InputTestLine(.note, "swipe sideways: 1 begun, 2 steps, 1 ended, 0 cancelled, amounts from -0.250 to 0.500"),
            InputTestLine(.pass, "every gesture was brought to an end, and every step was played"),
        ])
        var open = tally
        open.add(step(.magnify, .began))
        XCTAssertEqual(open.lines.last, InputTestLine(.fail, "a pinch has no end"))
        var lost = tally
        lost.add(step(.smartMagnify, .none), isPlayed: false)
        XCTAssertEqual(lost.lines.last, InputTestLine(.fail, "1 steps could not be played"))
    }

    // MARK: What follows from the answers

    private func finding(_ kind: GestureKind = .swipeSideways, isSeen: Bool? = true, macReacts: Bool? = false, follows: Bool? = true,
                         isRightWay: Bool? = true, getsStuck: Bool? = false, getsStuckAtTheEnd: Bool? = false,
                         ownWorks: Bool? = true, runsOnce: Bool? = nil, shortcutWay: Bool? = nil) -> GestureFinding {
        var finding = GestureFinding(kind: kind)
        finding.isSeen = isSeen
        finding.macReacts = macReacts
        finding.follows = follows
        finding.isRightWay = isRightWay
        finding.getsStuck = getsStuck
        finding.getsStuckAtTheEnd = getsStuckAtTheEnd
        finding.ownWorks = ownWorks
        finding.shortcutRunsOnce = runsOnce
        finding.isShortcutRightWay = shortcutWay
        return finding
    }

    func testOnlyAKindThatPassesEverythingIsShared() {
        XCTAssertEqual(finding().advice, .steps)
        for missing in [finding(isSeen: nil), finding(macReacts: nil), finding(follows: nil), finding(isRightWay: nil), finding(getsStuck: nil),
                        finding(getsStuckAtTheEnd: nil), GestureFinding(kind: .magnify)] {
            XCTAssertNotEqual(missing.advice, .steps)
        }
        XCTAssertEqual(finding(getsStuck: nil).advice, .unclear)
        XCTAssertEqual(finding(.smartMagnify, isRightWay: nil, getsStuckAtTheEnd: nil).advice, .steps, "it has no way and no middle")
    }

    func testAKindThatTheMacBookReactsToStaysThere() {
        XCTAssertEqual(finding(isSeen: false, macReacts: nil, follows: nil).advice, .leave)
        XCTAssertEqual(finding(macReacts: true).advice, .leave)
        XCTAssertEqual(finding(isSeen: nil, macReacts: nil, follows: nil).advice, .unclear, "the user made none")
        XCTAssertEqual(finding(macReacts: true, follows: false, runsOnce: true, shortcutWay: true).advice, .leave)
    }

    func testTheShortcutStandsIn() {
        XCTAssertEqual(finding(follows: false, runsOnce: true, shortcutWay: true).advice, .shortcut)
        XCTAssertEqual(finding(getsStuck: true, runsOnce: true, shortcutWay: true).advice, .shortcut)
        XCTAssertEqual(finding(follows: false, runsOnce: false).advice, .leave)
        XCTAssertEqual(finding(follows: false).advice, .unclear)
        XCTAssertEqual(finding(.magnify, follows: false).advice, .leave, "a pinch has none")
    }

    /// That is only a sign in this app.
    func testTheWrongWayIsNoReasonToGiveUp() {
        XCTAssertEqual(finding(isRightWay: false).advice, .turnAround)
        XCTAssertEqual(finding(isRightWay: false, getsStuck: nil).advice, .unclear)
        XCTAssertEqual(finding(isRightWay: false, getsStuck: true, runsOnce: false).advice, .leave)
    }

    func testWhatToWriteIntoTheApp() {
        let findings = [finding(.magnify), finding(.rotate, macReacts: true), finding(.swipeSideways, follows: false, runsOnce: true, shortcutWay: true),
                        finding(.swipeUpDown)]
        XCTAssertEqual(GestureFinding.settings(findings),
                       ["gestures: magnify, swipeUpDown", "gesturesAsShortcuts: swipeSideways", "gesturesThatEndHere: none"])
        XCTAssertEqual(GestureFinding.settings([]), ["gestures: none", "gesturesAsShortcuts: none", "gesturesThatEndHere: none"])
    }

    // MARK: What the Dock of this Mac says

    func testAKindThatBreaksTheMacBooksOwnGesturesStaysThere() {
        for kind in GestureKind.allCases {
            XCTAssertEqual(finding(kind, ownWorks: false).advice, .leave, "\(kind)")
            XCTAssertEqual(finding(kind, ownWorks: nil).advice, .unclear, "\(kind)")
        }
        XCTAssertEqual(finding(follows: nil, ownWorks: false).advice, .leave)
        XCTAssertEqual(finding(follows: false, ownWorks: false, runsOnce: true, shortcutWay: true).advice, .leave, "a shortcut swallows it too")
        XCTAssertTrue(finding(ownWorks: false).line.text.contains("own gestures stop working"))
        XCTAssertEqual(GestureFinding.settings([finding(ownWorks: false)])[0], "gestures: none")
    }

    func testTheWayThatWorkedIsKept() {
        var steps = finding(), shortcut = finding(.swipeUpDown, follows: false, runsOnce: true, shortcutWay: true), failed = finding(.spread, ownWorks: false)
        steps.endsHere = true
        shortcut.endsHere = true
        failed.endsHere = true
        XCTAssertEqual(steps.advice, .steps)
        XCTAssertEqual(GestureFinding.settings([steps, shortcut, failed])[2], "gesturesThatEndHere: swipeSideways, swipeUpDown")
        XCTAssertTrue(steps.line.text.contains("its last event"))
    }

    // MARK: The shortcut's direction

    func testAShortcutInTheWrongDirectionOnlyNeedsItsSign() {
        XCTAssertEqual(finding(follows: false, runsOnce: true, shortcutWay: false).advice, .turnAround)
        XCTAssertEqual(finding(follows: false, runsOnce: true, shortcutWay: nil).advice, .unclear)
        XCTAssertEqual(finding(follows: false, runsOnce: false, shortcutWay: false).advice, .leave)
        XCTAssertEqual(finding(follows: false, runsOnce: nil, shortcutWay: false).advice, .unclear)
    }

    // MARK: Overlap

    func testARotationThatCancelsAPinchIsCounted() {
        var tally = GestureTally()
        [step(.magnify, .began), step(.magnify, .changed, 0.1), step(.rotate, .began), step(.magnify, .changed, 0.1)].forEach { tally.add($0) }
        XCTAssertEqual(tally.overlaps(of: .magnify), [.rotate: 1])
        XCTAssertEqual(tally.overlaps(of: .rotate), [:])
        XCTAssertFalse(tally.isInTheMiddle(of: .magnify, after: 0), "the iMac was told that it is over")
        XCTAssertTrue(tally.notes.contains(InputTestLine(.note, "a rotation began during a pinch and cancelled it: 1 times")))
    }

    /// That is what the iMac gets.
    func testCancelledRightBeforeTheOther() {
        var tally = GestureTally()
        [step(.magnify, .began), step(.magnify, .cancelled), step(.rotate, .began), step(.rotate, .ended),
         step(.magnify, .began), step(.magnify, .cancelled), step(.magnify, .began), step(.magnify, .ended), step(.rotate, .began),
         step(.rotate, .ended)].forEach { tally.add($0) }
        XCTAssertEqual(tally.overlaps(of: .magnify), [.rotate: 1])
        XCTAssertEqual(tally.lines.last?.mark, .pass)
    }

    func testTheOverlapIsNamedAsTheCause() {
        var tally = GestureTally()
        [step(.magnify, .began), step(.rotate, .began)].forEach { tally.add($0) }
        var bad = finding(.magnify, follows: false), good = finding(.magnify)
        bad.add(tally)
        bad.add(tally)
        good.add(tally)
        XCTAssertTrue(bad.line.text.hasSuffix("A rotation began during it and cancelled it 2 times, which can be the cause"), bad.line.text)
        XCTAssertFalse(good.line.text.contains("cause"))
    }

    /// Nobody asked whether the iMac follows then, so an overlap has nothing to do with it.
    func testTheOverlapIsNoCauseWhenTheTestEndedForAnotherReason() {
        var tally = GestureTally()
        [step(.magnify, .began), step(.rotate, .began)].forEach { tally.add($0) }
        for var left in [finding(.magnify, macReacts: true, follows: nil, getsStuck: nil),
                         finding(.magnify, follows: nil, getsStuck: nil, ownWorks: false),
                         finding(.magnify, isSeen: false, macReacts: nil, follows: nil, getsStuck: nil, ownWorks: nil)] {
            left.add(tally)
            XCTAssertFalse(left.line.text.contains("cause"), left.line.text)
        }
        var open = finding(.magnify, getsStuck: nil)
        open.add(tally)
        XCTAssertTrue(open.line.text.contains("cause"), open.line.text)
    }

    /// The swipe was tried again, with its last event left to this Mac.
    func testOnlyAYesEndsANo() {
        let first = finding(ownWorks: false)
        for (answer, expected) in [(nil, false), (false, false), (true, true)] as [(Bool?, Bool)] {
            var second = finding(follows: nil, ownWorks: answer)
            second.endsHere = true
            let kept = first.triedAgain(second)
            XCTAssertEqual(kept.ownWorks, expected)
            XCTAssertTrue(kept.endsHere)
        }
        XCTAssertNil(finding(ownWorks: nil).triedAgain(finding(ownWorks: nil)).ownWorks)
    }

    // MARK: Control that ends in the middle

    func testOnlyAnEndInTheMiddleCounts() {
        var cuts = GestureCuts(2), middle = GestureTally(), over = GestureTally()
        [step(.swipeSideways, .began), step(.swipeSideways, .changed, 0.2)].forEach {
            middle.add($0)
            over.add($0)
        }
        over.add(step(.swipeSideways, .ended, 0.2))
        XCTAssertTrue(cuts.add(middle, of: .swipeSideways))
        XCTAssertFalse(cuts.add(over, of: .swipeSideways))
        XCTAssertFalse(cuts.add(GestureTally(), of: .swipeSideways))
        XCTAssertEqual(cuts.count, 1)
        XCTAssertFalse(cuts.isComplete || cuts.isOver)
        XCTAssertTrue(cuts.add(middle, of: .swipeSideways))
        XCTAssertTrue(cuts.isComplete && cuts.isOver)
    }

    func testRoundsThatDoNotCountComeToAnEnd() {
        var cuts = GestureCuts(2)
        for _ in 0 ..< 4 { cuts.add(GestureTally(), of: .rotate) }
        XCTAssertTrue(cuts.isOver)
        XCTAssertFalse(cuts.isComplete)
    }

    // MARK: Before the test

    func testAnOldIMacAppFailsTheTestAtOnce() {
        XCTAssertNil(InputTestLine.trouble(iMacTakesGestures: true))
        let trouble = InputTestLine.trouble(iMacTakesGestures: false)
        XCTAssertEqual(trouble?.mark, .fail)
        XCTAssertEqual(trouble?.text, "Lendlight Display on the iMac is too old for gestures. Update it, then test again")
    }

    func testKindsByTheirWords() {
        XCTAssertEqual(GestureKind.toTest([]), [.magnify, .smartMagnify, .rotate, .spread, .swipeUpDown, .swipeSideways])
        XCTAssertEqual(GestureKind.toTest(["sideways", "pinch", "pinch"]), [.magnify, .swipeSideways])
        XCTAssertEqual(GestureKind.toTest(GestureKind.allCases.map(\.word)).map(Set.init), Set(GestureKind.allCases))
        XCTAssertNil(GestureKind.toTest(["pinch", "swipe"]))
    }
}
