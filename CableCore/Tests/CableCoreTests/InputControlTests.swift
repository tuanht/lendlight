import CableCore
import XCTest

final class InputControlTests: XCTestCase {
    private static let a: UInt32 = 0x070004, capsLock: UInt32 = 0x070039

    private func controlling(at time: TimeInterval = 0, limit: TimeInterval? = nil) -> InputControl {
        var c = InputControl()
        _ = c.begin(edge: .right, position: 0.5, held: [], buttons: [], isCapsLockOn: false, limit: limit, at: time)
        return c
    }

    private func key(_ isDown: Bool, isRepeat: Bool = false) -> (InputRouter.Captured, InputEvent) {
        (.key(Self.a, isDown: isDown, isRepeat: isRepeat), .key(usage: Self.a, isDown: isDown, isRepeat: isRepeat))
    }

    private func scroll(_ phase: GesturePhase, momentum: GesturePhase = .none) -> (InputRouter.Captured, InputEvent) {
        (.scroll(phase: phase, momentum: momentum), .scroll(step(phase, momentum, y: 3)))
    }

    private func step(_ phase: GesturePhase, _ momentum: GesturePhase, y: Double = 0) -> ScrollStep {
        ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: y, fixedX: 0, fixedY: y, isContinuous: true, phase: phase, momentum: momentum)
    }

    // MARK: Controlling

    func testItBeginsWithEnter() {
        var c = InputControl()
        XCTAssertEqual(c.begin(edge: .top, position: 0.25, held: [], buttons: [], isCapsLockOn: false, limit: nil, at: 0),
                       [.send(.enter(edge: .top, position: 0.25))])
        XCTAssertTrue(c.isControlling && c.needsTap)
        XCTAssertEqual(c.begin(edge: .top, position: 0.25, held: [], buttons: [], isCapsLockOn: false, limit: nil, at: 0), [], "only once")
    }

    func testEventsGoOverAndNotToThisMac() {
        var c = controlling()
        for (captured, event) in [key(true), key(false), (.move, .move(dx: 1, dy: 0)), scroll(.began)] {
            let answer = c.captured(captured, event, at: 0.1)
            XCTAssertFalse(answer.passes)
            XCTAssertEqual(answer.commands, [.send(event)])
        }
    }

    /// Mission Control has a key code that no USB usage stands for here. It must not open on the MacBook.
    func testAKeyThatCannotBeSentGoesNowhere() {
        var c = controlling()
        let answer = c.captured(.key(0xFFFF_00A0, isDown: true), nil, at: 0.1)
        XCTAssertFalse(answer.passes)
        XCTAssertEqual(answer.commands, [])
    }

    func testAliveGoesOutAllTheTime() {
        var c = controlling()
        var sent = 0
        for tick in 1 ... 40 {
            let time = Double(tick) * 0.05
            c.heard(at: time)
            _ = c.captured(.move, .move(dx: 1, dy: 0), at: time)
            sent += c.tick(at: time).filter { $0 == .send(.alive) }.count
        }
        XCTAssertEqual(sent, 20, accuracy: 1)
    }

    // MARK: The end

    func testTheShortcutEndsIt() {
        var c = controlling()
        // Also when the silence would end it with the next event: the MacBook must not get the K.
        let answer = c.captured(.switchShortcut, nil, at: 1)
        XCTAssertFalse(answer.passes)
        XCTAssertEqual(answer.commands.prefix(2), [.ended(.shortcut), .send(.releaseAll)])
        XCTAssertFalse(c.isControlling)
    }

    func testSilenceEndsItWithinHalfASecond() {
        var c = controlling()
        c.heard(at: 1)
        XCTAssertFalse(c.tick(at: 1.35).contains(.ended(.silence)))
        XCTAssertEqual(c.tick(at: 1.41), [.ended(.silence), .send(.releaseAll), .removeTap])
    }

    /// The timer may be late, but the next key press must not get lost.
    func testTheFirstEventAfterSilenceIsForThisMac() {
        var c = controlling()
        let (captured, event) = key(true)
        let answer = c.captured(captured, event, at: 5)
        XCTAssertTrue(answer.passes)
        XCTAssertEqual(answer.commands, [.ended(.silence), .send(.releaseAll), .removeTap])
    }

    func testTheTimeLimitEndsIt() {
        var c = controlling(limit: 10)
        c.heard(at: 9.9)
        XCTAssertFalse(c.tick(at: 9.9).contains(.ended(.timeLimit)))
        XCTAssertTrue(c.tick(at: 10).contains(.ended(.timeLimit)))
    }

    func testEveryOtherReasonEndsIt() {
        for reason in [InputControl.End.pushedBack(position: 0.5), .stoppedByIMac, .connection, .screenOff, .noGuard, .app] {
            var c = controlling()
            XCTAssertEqual(c.end(reason, at: 1), [.ended(reason), .send(.releaseAll), .removeTap])
            XCTAssertEqual(c.end(reason, at: 1), [], "only once")
            XCTAssertFalse(c.needsTap)
        }
    }

    /// The iMac would otherwise wait for the rest, and a page there would hang between two places.
    func testARunningScrollIsCancelled() {
        for (last, cancelled) in [(scroll(.changed), step(.cancelled, .none)), (scroll(.none, momentum: .changed), step(.none, .cancelled))] {
            var c = controlling()
            _ = c.captured(.scroll(phase: .began, momentum: .none), scroll(.began).1, at: 0.1)
            _ = c.captured(last.0, last.1, at: 0.2)
            XCTAssertEqual(c.end(.connection, at: 0.3), [.ended(.connection), .send(.scroll(cancelled)), .send(.releaseAll)])
        }
    }

    func testAFinishedScrollIsNotCancelled() {
        var c = controlling()
        _ = c.captured(.scroll(phase: .began, momentum: .none), scroll(.began).1, at: 0.1)
        _ = c.captured(.scroll(phase: .none, momentum: .ended), scroll(.none, momentum: .ended).1, at: 0.2)
        XCTAssertEqual(c.end(.connection, at: 0.3), [.ended(.connection), .send(.releaseAll), .removeTap])
    }

    // MARK: What is left over

    func testTheTapStaysForAHeldKey() {
        var c = controlling()
        _ = c.captured(key(true).0, key(true).1, at: 0.1)
        XCTAssertEqual(c.end(.connection, at: 0.2), [.ended(.connection), .send(.releaseAll)])
        XCTAssertTrue(c.needsTap)
        let other = c.captured(.key(0x070005, isDown: true), .key(usage: 0x070005, isDown: true, isRepeat: false), at: 0.3)
        XCTAssertTrue(other.passes)
        XCTAssertEqual(other.commands, [])
        let release = c.captured(key(false).0, key(false).1, at: 0.4)
        XCTAssertFalse(release.passes)
        XCTAssertEqual(release.commands, [.removeTap])
        XCTAssertFalse(c.needsTap)
    }

    func testTheTapGoesEvenIfTheKeyIsNeverReleased() {
        var c = controlling()
        _ = c.captured(key(true).0, key(true).1, at: 0.1)
        _ = c.end(.connection, at: 1)
        XCTAssertEqual(c.tick(at: 3.9), [])
        XCTAssertEqual(c.tick(at: 4), [.removeTap])
        XCTAssertTrue(c.captured(key(false).0, key(false).1, at: 4.1).passes, "forgotten")
    }

    func testTheTapWaitsForTheRestOfAScroll() {
        var c = controlling()
        _ = c.captured(scroll(.began).0, scroll(.began).1, at: 0.1)
        _ = c.end(.connection, at: 1)
        let rest = c.captured(scroll(.none, momentum: .changed).0, scroll(.none, momentum: .changed).1, at: 2)
        XCTAssertFalse(rest.passes)
        XCTAssertEqual(rest.commands, [])
        XCTAssertEqual(c.tick(at: 5.9), [])
        XCTAssertEqual(c.tick(at: 6), [.removeTap], "nothing tells when it is over")
    }

    func testControlCanBeginAgainMeanwhile() {
        var c = controlling()
        _ = c.captured(key(true).0, key(true).1, at: 0.1)
        _ = c.end(.connection, at: 0.2)
        XCTAssertEqual(c.begin(edge: .right, position: 0, held: [Self.a], buttons: [], isCapsLockOn: false, limit: nil, at: 0.3),
                       [.send(.enter(edge: .right, position: 0))])
        c.heard(at: 4)
        XCTAssertFalse(c.tick(at: 4).contains(.removeTap), "the old time limit is over")
        XCTAssertFalse(c.captured(key(false).0, key(false).1, at: 4).passes)
    }

    /// macOS turned it off, so releases may have gone unseen.
    func testAStoppedTapForgetsEverything() {
        for reason in [InputControl.End.tapStopped, .noPermission] {
            var c = controlling()
            _ = c.captured(key(true).0, key(true).1, at: 0.1)
            _ = c.captured(scroll(.began).0, scroll(.began).1, at: 0.1)
            XCTAssertEqual(c.tapStopped(reason), [.ended(reason), .send(.scroll(step(.cancelled, .none))), .send(.releaseAll), .removeTap])
            XCTAssertTrue(c.captured(key(false).0, key(false).1, at: 0.2).passes)
            XCTAssertEqual(c.tapStopped(reason), [])
        }
        var c = controlling()
        _ = c.captured(key(true).0, key(true).1, at: 0.1)
        _ = c.end(.connection, at: 0.2)
        XCTAssertEqual(c.tapStopped(.noPermission), [.removeTap], "after the end too")
    }

    // MARK: Caps Lock

    /// It is a state and no held key: whoever turned it on for the iMac can still turn it off on the MacBook.
    func testCapsLockIsSentAsAState() {
        var c = controlling()
        let on = c.capsLock(isOn: true, at: 0.1)
        XCTAssertFalse(on.passes)
        XCTAssertEqual(on.commands, [.send(.key(usage: Self.capsLock, isDown: true, isRepeat: false))])
        XCTAssertEqual(c.end(.connection, at: 0.2), [.ended(.connection), .send(.releaseAll), .removeTap], "nothing to wait for")
        XCTAssertTrue(c.capsLock(isOn: false, at: 0.3).passes)
    }

    func testCapsLockThatIsOnGoesAlong() {
        var c = InputControl()
        XCTAssertEqual(c.begin(edge: .right, position: 0, held: [], buttons: [], isCapsLockOn: true, limit: nil, at: 0),
                       [.send(.enter(edge: .right, position: 0)), .send(.key(usage: Self.capsLock, isDown: true, isRepeat: false))])
    }

    // MARK: A key that is held on after the end

    private func endedWithAHeldKey() -> InputControl {
        var c = controlling()
        _ = c.captured(key(true).0, key(true).1, at: 0.1)
        _ = c.end(.connection, at: 0.2)
        return c
    }

    /// Otherwise a held Delete would begin to delete text on this Mac.
    func testRepeatsOfAHeldKeyKeepItFromThisMac() {
        var c = endedWithAHeldKey()
        for step in 1 ... 40 {
            let time = 0.2 + Double(step) * 0.5
            XCTAssertFalse(c.captured(key(true, isRepeat: true).0, key(true, isRepeat: true).1, at: time).passes, "\(time)")
            XCTAssertEqual(c.tick(at: time), [])
        }
        let release = c.captured(key(false).0, key(false).1, at: 20.5)
        XCTAssertFalse(release.passes)
        XCTAssertEqual(release.commands, [.removeTap])
    }

    func testTheWaitGoesOnOnlyFromTheLastRepeat() {
        var c = endedWithAHeldKey()
        _ = c.captured(key(true, isRepeat: true).0, key(true, isRepeat: true).1, at: 2)
        // Another key proves nothing about this one.
        XCTAssertTrue(c.captured(.key(0x070005, isDown: true), nil, at: 4).passes)
        XCTAssertEqual(c.tick(at: 4.9), [])
        XCTAssertEqual(c.tick(at: 5), [.removeTap])
    }

    func testNoHeldKeyKeepsTheTapForever() {
        var c = endedWithAHeldKey()
        var time = 0.2, commands: [InputControl.Command] = []
        while commands.isEmpty, time < 60 {
            time += 0.1
            commands = c.captured(key(true, isRepeat: true).0, key(true, isRepeat: true).1, at: time).commands
        }
        XCTAssertEqual(commands, [.removeTap])
        XCTAssertEqual(time, 30.2, accuracy: 0.11)
    }

    // MARK: Gestures

    private static let control: UInt32 = 0x0700E0, right: UInt32 = 0x07004F, left: UInt32 = 0x070050,
                       down: UInt32 = 0x070051, up: UInt32 = 0x070052

    private func sharing(_ steps: Set<GestureKind>, _ shortcuts: Set<GestureKind> = []) -> InputControl {
        var c = InputControl()
        _ = c.begin(edge: .right, position: 0.5, held: [], buttons: [], isCapsLockOn: false,
                    gestures: GestureSharing(steps: steps, shortcuts: shortcuts), limit: nil, at: 0)
        return c
    }

    private func gesture(_ kind: GestureKind, _ phase: GesturePhase, _ amount: Double = 0, x: Double = 0) -> GestureStep {
        GestureStep(kind: kind, phase: phase, amount: amount, velocityX: x, velocityY: 0)
    }

    private func catchIt(_ c: inout InputControl, _ step: GestureStep, at time: TimeInterval = 0.1) -> InputControl.Answer {
        c.captured(.gesture(step.kind, step.phase), .gesture(step), at: time)
    }

    private func strokes(_ keys: [(UInt32, Bool)]) -> [InputControl.Command] {
        keys.map { .send(.key(usage: $0.0, isDown: $0.1, isRepeat: false)) }
    }

    func testGesturesGoOver() {
        var c = sharing([.magnify, .smartMagnify])
        for step in [gesture(.magnify, .began), gesture(.magnify, .changed, 0.1), gesture(.magnify, .ended), gesture(.smartMagnify, .none)] {
            let answer = catchIt(&c, step)
            XCTAssertFalse(answer.passes)
            XCTAssertEqual(answer.commands, [.send(.gesture(step))])
        }
        let resting = catchIt(&c, gesture(.magnify, .mayBegin))
        XCTAssertFalse(resting.passes)
        XCTAssertEqual(resting.commands, [], "nothing that the iMac could play")
    }

    /// The default.
    func testWithoutSharedGesturesTheMacBookKeepsThem() {
        var c = controlling()
        for kind in GestureKind.allCases {
            for phase in [GesturePhase.none, .mayBegin, .began, .changed, .ended, .cancelled] {
                let answer = catchIt(&c, gesture(kind, phase, 0.5))
                XCTAssertTrue(answer.passes, "\(kind) \(phase)")
                XCTAssertEqual(answer.commands, [])
            }
        }
        XCTAssertTrue(c.captured(.gesturePart, nil, at: 0.1).passes)
    }

    func testAnOpenGestureIsCancelledFirst() {
        for kind in [GestureKind.magnify, .rotate, .swipeSideways, .swipeUpDown, .spread] {
            var c = sharing([kind])
            _ = catchIt(&c, gesture(kind, .began))
            _ = catchIt(&c, gesture(kind, .changed, 0.4))
            let amount = kind == .magnify || kind == .rotate ? 0 : 0.4
            let expected: [InputControl.Command] = [.send(.gesture(gesture(kind, .cancelled, amount))), .send(.releaseAll)]
            var byShortcut = c, bySilence = c, byTap = c
            XCTAssertEqual(byShortcut.captured(.switchShortcut, nil, at: 0.2).commands, [.ended(.shortcut)] + expected, "\(kind)")
            XCTAssertEqual(bySilence.tick(at: 1), [.ended(.silence)] + expected, "\(kind)")
            XCTAssertEqual(byTap.tapStopped(.tapStopped), [.ended(.tapStopped)] + expected + [.removeTap], "\(kind)")
            XCTAssertEqual(c.end(.stoppedByIMac, at: 0.2), [.ended(.stoppedByIMac)] + expected, "\(kind)")
        }
    }

    func testAFinishedGestureIsNotCancelled() {
        var c = sharing([.swipeSideways, .smartMagnify])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .ended, 1))
        _ = catchIt(&c, gesture(.smartMagnify, .none))
        XCTAssertEqual(c.end(.app, at: 0.2), [.ended(.app), .send(.releaseAll), .removeTap])
    }

    func testTheTapWaitsForTheRestOfAGesture() {
        var c = sharing([.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = c.end(.app, at: 1)
        XCTAssertTrue(c.needsTap)
        let next = catchIt(&c, gesture(.swipeSideways, .changed, 0.5), at: 1.2)
        XCTAssertFalse(next.passes)
        XCTAssertEqual(next.commands, [])
        let last = catchIt(&c, gesture(.swipeSideways, .ended, 0.5), at: 1.4)
        XCTAssertFalse(last.passes)
        XCTAssertEqual(last.commands, [.removeTap])
    }

    func testTheTapGoesEvenIfAGestureNeverEnds() {
        var c = sharing([.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = c.end(.app, at: 1)
        XCTAssertEqual(c.tick(at: 5.9), [])
        XCTAssertEqual(c.tick(at: 6), [.removeTap])
    }

    /// A swipe that the user holds goes on for as long as they like.
    func testAGestureThatGoesOnIsWaitedForLonger() {
        var c = sharing([.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = c.end(.app, at: 1)
        for time in [5.0, 9, 13, 17, 21, 25, 29] {
            let answer = catchIt(&c, gesture(.swipeSideways, .changed, 0.5), at: time)
            XCTAssertFalse(answer.passes)
            XCTAssertEqual(answer.commands, [])
        }
        XCTAssertEqual(c.tick(at: 31), [.removeTap], "but not for ever")
    }

    // MARK: Swipes as shortcuts

    /// What goes over from now until the shortcut is over, and how long that takes.
    private func rest(_ c: inout InputControl, _ first: [InputControl.Command], at time: TimeInterval) -> ([InputControl.Command], TimeInterval) {
        var sent = first, now = time
        while case .wait(let pause)? = sent.last {
            sent.removeLast()
            XCTAssertEqual(c.goOn(at: now + pause / 2), [], "too early")
            now += pause
            sent += c.goOn(at: now)
        }
        return (sent, now - time)
    }

    func testASwipeBecomesOneShortcutAtItsEnd() {
        for (kind, amount, arrow) in [(GestureKind.swipeSideways, 0.3, Self.right), (.swipeSideways, -0.3, Self.left),
                                      (.swipeUpDown, 0.3, Self.up), (.swipeUpDown, -0.3, Self.down)] {
            var c = sharing([], [kind])
            for step in [gesture(kind, .began), gesture(kind, .changed, amount)] {
                let answer = catchIt(&c, step)
                XCTAssertFalse(answer.passes)
                XCTAssertEqual(answer.commands, [])
            }
            let first = catchIt(&c, gesture(kind, .ended, amount)).commands
            XCTAssertEqual(first, strokes([(Self.control, true)]) + [.wait(0.01)], "macOS can miss keys that are not held")
            let (sent, seconds) = rest(&c, first, at: 0.1)
            XCTAssertEqual(sent, strokes([(Self.control, true), (arrow, true), (arrow, false), (Self.control, false)]))
            XCTAssertEqual(seconds, 0.04, accuracy: 0.001)
            XCTAssertEqual(c.goOn(at: 0.3), [])
            XCTAssertEqual(c.end(.app, at: 0.2), [.ended(.app), .send(.releaseAll), .removeTap])
        }
    }

    /// The iMac lets go of what is down then.
    func testControlThatEndsDuringAShortcutSendsNoMoreOfIt() {
        for steps in 0 ... 2 {
            var c = sharing([], [.swipeSideways])
            _ = catchIt(&c, gesture(.swipeSideways, .began))
            _ = catchIt(&c, gesture(.swipeSideways, .ended, 0.5))
            for step in 0 ..< steps { XCTAssertFalse(c.goOn(at: 0.13 + Double(step) * 0.03).isEmpty) }
            XCTAssertEqual(c.end(.app, at: 0.2), [.ended(.app), .send(.releaseAll), .removeTap])
            XCTAssertEqual(c.goOn(at: 0.3), [])
        }
    }

    /// Otherwise the iMac would take it together with Control.
    func testTheNextKeyOrClickWaitsForTheWholeShortcut() {
        let keys = strokes([(Self.right, true), (Self.right, false), (Self.control, false)])
        for (captured, event) in [key(true), (.button(0, isDown: true), .button(number: 0, isDown: true, clickCount: 1)), scroll(.began)] {
            var c = sharing([], [.swipeSideways])
            _ = catchIt(&c, gesture(.swipeSideways, .began))
            _ = catchIt(&c, gesture(.swipeSideways, .ended, 0.5))
            XCTAssertEqual(c.captured(captured, event, at: 0.101).commands, keys + [.send(event)])
            XCTAssertEqual(c.goOn(at: 0.2), [])
        }
        var c = sharing([], [.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .ended, 0.5))
        XCTAssertEqual(c.captured(.move, .move(dx: 1, dy: 0), at: 0.101).commands, [.send(.move(dx: 1, dy: 0))])
        XCTAssertEqual(c.capsLock(isOn: true, at: 0.102).commands.dropLast(), keys[...])
    }

    /// In case the app is not called in time.
    func testATickGoesOnWithAShortcut() {
        var c = sharing([], [.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .ended, 0.5))
        XCTAssertTrue(c.tick(at: 0.15).contains(strokes([(Self.right, true)])[0]))
    }

    func testTheEndMayCarryNoAmount() {
        var c = sharing([], [.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .changed, -0.3))
        let first = catchIt(&c, gesture(.swipeSideways, .ended)).commands
        XCTAssertEqual(rest(&c, first, at: 0.1).0[1], strokes([(Self.left, true)])[0])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        XCTAssertEqual(catchIt(&c, gesture(.swipeSideways, .ended)).commands, [], "no direction, and not that of the one before")
    }

    func testACancelledSwipeIsNoShortcut() {
        var c = sharing([], [.swipeSideways])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .changed, 0.5))
        XCTAssertEqual(catchIt(&c, gesture(.swipeSideways, .cancelled, 0.5)).commands, [])
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        _ = catchIt(&c, gesture(.swipeSideways, .changed, 0.5))
        XCTAssertEqual(c.end(.app, at: 0.2), [.ended(.app), .send(.releaseAll)], "nor one that control ended")
        XCTAssertEqual(catchIt(&c, gesture(.swipeSideways, .ended, 0.5), at: 0.3).commands, [.removeTap])
    }

    /// Or the iMac would take the user's own Control for released.
    func testAShortcutLeavesAHeldControlKeyAlone() {
        var c = sharing([], [.swipeSideways])
        _ = c.captured(.key(Self.control, isDown: true), .key(usage: Self.control, isDown: true, isRepeat: false), at: 0.1)
        _ = catchIt(&c, gesture(.swipeSideways, .began))
        let first = catchIt(&c, gesture(.swipeSideways, .ended, 0.5)).commands
        XCTAssertEqual(rest(&c, first, at: 0.1).0, strokes([(Self.right, true), (Self.right, false)]))
    }
}

private func XCTAssertEqual(_ a: Int, _ b: Int, accuracy: Int, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(abs(a - b) <= accuracy, "\(a) is not near \(b)", file: file, line: line)
}
