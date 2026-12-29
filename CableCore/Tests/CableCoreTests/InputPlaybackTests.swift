import CableCore
import CoreGraphics
import XCTest

final class InputPlaybackTests: XCTestCase {
    private static let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private static let a: UInt32 = 0x070004, shift: UInt32 = 0x0700E1, capsLock: UInt32 = 0x070039
    private let middle = CGPoint(x: 1000, y: 700)

    private var p = InputPlayback()
    private var pointer = CGPoint.zero

    override func setUp() {
        p = InputPlayback()
        p.use(screens: [Self.screen], main: Self.screen)
        pointer = middle
    }

    /// The pointer goes where it is put at once, as on an idle iMac.
    private func receive(_ event: InputEvent, at time: TimeInterval = 0) -> [InputPlayback.Action]? {
        let actions = p.receive(event, pointer: pointer, at: time)
        follow(actions ?? [])
        return actions
    }

    private func follow(_ actions: [InputPlayback.Action]) {
        for case .post(let played) in actions { if case .move(let place, _, _, _) = played.what { pointer = place } }
    }

    private func enter(_ edge: ScreenEdge = .right, _ position: Double? = 0.5, at time: TimeInterval = 0) {
        XCTAssertNotNil(receive(.enter(edge: edge, position: position), at: time))
    }

    private func posted(_ actions: [InputPlayback.Action]?) -> [Played.What] {
        (actions ?? []).compactMap { if case .post(let played) = $0 { played.what } else { nil } }
    }

    private func key(_ usage: UInt32, _ isDown: Bool) -> InputEvent { .key(usage: usage, isDown: isDown, isRepeat: false) }

    // MARK: Beginning

    func testNothingIsPlayedBeforeEnter() {
        for event in [.move(dx: 1, dy: 1), key(Self.a, true), .button(number: 0, isDown: true, clickCount: 1), .alive] as [InputEvent] {
            XCTAssertNil(receive(event))
        }
        XCTAssertFalse(p.isControlled)
    }

    func testThePointerComesOutAtTheOppositeEdge() {
        for (edge, place) in [(ScreenEdge.right, CGPoint(x: 0, y: 720)), (.left, CGPoint(x: 2559, y: 720)),
                              (.top, CGPoint(x: 1280, y: 1439)), (.bottom, CGPoint(x: 1280, y: 0))] {
            enter(edge)
            XCTAssertEqual(pointer, place, "\(edge)")
        }
        enter(.right, 1)
        XCTAssertEqual(pointer, CGPoint(x: 0, y: 1439), "still on the screen")
    }

    func testThePointerStaysWhenItCrossedNoEdge() {
        for edge in [ScreenEdge.left, .right, .top, .bottom] {
            enter(edge, nil)
            XCTAssertEqual(pointer, middle, "\(edge)")
        }
        XCTAssertEqual(posted(receive(.move(dx: 10, dy: -5))), [.move(to: CGPoint(x: 1010, y: 695), dx: 10, dy: -5, button: nil)])
        // The way back is the same.
        pointer = CGPoint(x: 0, y: 360)
        enter(.right, nil)
        XCTAssertTrue(receive(.move(dx: -25, dy: 0))!.contains(.answer(.pushedBack(position: 0.25))))
    }

    func testEnterDeclaresUse() {
        XCTAssertEqual(receive(.enter(edge: .right, position: 0), at: 100)?.first, .declareUse)
        XCTAssertFalse(receive(.move(dx: 1, dy: 0), at: 129)!.contains(.declareUse))
        XCTAssertTrue(receive(.move(dx: 1, dy: 0), at: 130)!.contains(.declareUse))
        XCTAssertFalse(receive(.move(dx: 1, dy: 0), at: 131)!.contains(.declareUse))
        // Nobody uses it then.
        XCTAssertFalse(receive(.alive, at: 200)!.contains(.declareUse))
    }

    // MARK: Moving

    func testMovementsAreAddedToThePointer() {
        enter()
        XCTAssertEqual(posted(receive(.move(dx: 10.5, dy: -20))), [.move(to: CGPoint(x: 10.5, y: 700), dx: 11, dy: -20, button: nil)])
        XCTAssertEqual(posted(receive(.move(dx: 0.5, dy: 0))), [.move(to: CGPoint(x: 11, y: 700), dx: 0, dy: 0, button: nil)],
                       "whole points only, but none too many")
    }

    /// macOS needs a moment until it says where the pointer went. That isn't the iMac's own mouse.
    func testAPlaceReadTooEarlyChangesNothing() {
        enter()
        for step in 1 ... 10 {
            let actions = p.receive(.move(dx: 40, dy: 0), pointer: CGPoint(x: Double(max(0, step - 3)) * 40, y: 720), at: Double(step) * 0.008)
            XCTAssertEqual(posted(actions), [.move(to: CGPoint(x: Double(step) * 40, y: 720), dx: 40, dy: 0, button: nil)])
        }
        XCTAssertEqual(p.drift, .zero)
    }

    func testTheIMacsOwnMouseTakesOver() {
        enter()
        _ = receive(.move(dx: 100, dy: 0), at: 1)
        pointer = CGPoint(x: 600, y: 300)
        XCTAssertEqual(posted(receive(.move(dx: 10, dy: 0), at: 2)).first, .move(to: CGPoint(x: 610, y: 300), dx: 10, dy: 0, button: nil))
        XCTAssertEqual(p.drift, CGVector(dx: 500, dy: -420))
    }

    /// The last movement has no later one that would show it.
    func testAPointerThatMovedFurtherShowsAfterAMoment() {
        enter()
        _ = receive(.move(dx: 100, dy: 0), at: 1)
        pointer.x += 20
        _ = p.tick(pointer: pointer, at: 1.05)
        XCTAssertEqual(p.drift, .zero, "it may still be on its way")
        _ = p.tick(pointer: pointer, at: 1.2)
        XCTAssertEqual(p.drift, CGVector(dx: 20, dy: 0))
        _ = p.tick(pointer: pointer, at: 1.4)
        XCTAssertEqual(p.drift, CGVector(dx: 20, dy: 0), "counted once")
    }

    func testPushingBack() {
        enter(.right, 0.25)
        XCTAssertFalse(receive(.move(dx: -15, dy: 0))!.contains { if case .answer = $0 { true } else { false } })
        XCTAssertTrue(receive(.move(dx: -15, dy: 0))!.contains(.answer(.pushedBack(position: 0.25))))
    }

    func testNoPushingBackWithAButton() {
        enter()
        _ = receive(.button(number: 0, isDown: true, clickCount: 1))
        XCTAssertFalse(receive(.move(dx: -100, dy: 0))!.contains { if case .answer = $0 { true } else { false } })
    }

    // MARK: Buttons and scrolling

    func testDraggingAndClickCounts() {
        enter()
        _ = receive(.move(dx: 10, dy: 0))
        let place = CGPoint(x: 10, y: 720)
        XCTAssertEqual(posted(receive(.button(number: 0, isDown: true, clickCount: 2))), [.button(0, isDown: true, clickCount: 2, at: place)])
        XCTAssertEqual(posted(receive(.move(dx: 1, dy: 0))), [.move(to: CGPoint(x: 11, y: 720), dx: 1, dy: 0, button: 0)])
        _ = receive(.button(number: 0, isDown: false, clickCount: 2))
        XCTAssertEqual(posted(receive(.move(dx: 1, dy: 0))), [.move(to: CGPoint(x: 12, y: 720), dx: 1, dy: 0, button: nil)])
    }

    /// Any number is valid on the wire, but macOS knows 32.
    func testOddButtonsAndKeysArePlayedAsNothing() {
        enter()
        XCTAssertEqual(posted(receive(.button(number: 32, isDown: true, clickCount: 1))), [])
        XCTAssertEqual(posted(receive(key(0x07FFFF, true))), [])
        XCTAssertEqual(posted(receive(.releaseAll)), [], "and nothing of them is held")
    }

    func testAScrollThatIsCutOffIsCancelled() {
        enter()
        let step = ScrollStep(lineX: 1, lineY: 2, pointX: 3, pointY: 4, fixedX: 5, fixedY: 6, isContinuous: true, phase: .changed, momentum: .none)
        XCTAssertEqual(posted(receive(.scroll(step))), [.scroll(step, at: CGPoint(x: 0, y: 720))])
        let last = ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: 0, fixedX: 0, fixedY: 0, isContinuous: true, phase: .cancelled, momentum: .none)
        XCTAssertEqual(posted(p.end(pointer: pointer)), [.scroll(last, at: CGPoint(x: 0, y: 720))])
        XCTAssertEqual(p.end(pointer: pointer), [])
    }

    // MARK: Keys

    func testModifiersComeFromTheHeldKeys() {
        enter()
        let shifted: UInt64 = 0x20000 | 0x2
        func flags(_ actions: [InputPlayback.Action]?) -> [UInt64] {
            (actions ?? []).compactMap { if case .post(let played) = $0 { played.flags } else { nil } }
        }
        XCTAssertEqual(flags(receive(key(Self.shift, true))), [shifted])
        XCTAssertEqual(flags(receive(key(Self.a, true))), [shifted])
        XCTAssertEqual(flags(receive(.move(dx: 1, dy: 0))), [shifted])
        XCTAssertEqual(flags(receive(key(Self.shift, false))), [0])
        XCTAssertEqual(flags(receive(key(Self.capsLock, true))), [0x10000])
        XCTAssertEqual(flags(receive(key(Self.a, false))), [0x10000])
    }

    func testVolumeAndMediaKeys() {
        enter()
        XCTAssertEqual(posted(receive(key(0x0C00E9, true))), [.mediaKey(0, isDown: true, isRepeat: false)])
        XCTAssertEqual(posted(receive(key(0x0C00CD, true))), [.mediaKey(16, isDown: true, isRepeat: false)])
        XCTAssertEqual(posted(receive(key(Self.a, true))), [.key(0, isDown: true, isRepeat: false)])
    }

    // MARK: Letting go

    /// The last pressed first, each with the modifiers that are still down then.
    private func assertReleased(_ actions: [InputPlayback.Action]?, _ text: String) {
        let releases = (actions ?? []).compactMap { action -> Played? in if case .post(let played) = action { played } else { nil } }
        XCTAssertEqual(releases, [Played(.button(0, isDown: false, clickCount: 1, at: pointer), flags: 0x20002),
                                  Played(.key(0, isDown: false, isRepeat: false), flags: 0x20002),
                                  Played(.key(56, isDown: false, isRepeat: false), flags: 0)], text)
    }

    private func hold(at time: TimeInterval = 0) {
        _ = receive(key(Self.shift, true), at: time); _ = receive(key(Self.a, true), at: time)
        _ = receive(.button(number: 0, isDown: true, clickCount: 1), at: time)
    }

    func testEverythingIsReleasedWhenControlEnds() {
        enter(); hold()
        assertReleased(receive(.releaseAll), "releaseAll")
        XCTAssertFalse(p.isControlled)
        XCTAssertNil(receive(key(Self.a, true)), "over")
        enter(); hold()
        assertReleased(p.end(pointer: pointer), "the connection ended")
        XCTAssertFalse(p.isControlled)
    }

    func testAnotherEnterReleasesFirst() {
        enter(); hold()
        let before = pointer
        let actions = p.receive(.enter(edge: .right, position: 0), pointer: pointer, at: 1)!
        XCTAssertEqual(posted(actions).count, 4)
        XCTAssertEqual(posted(actions).first, .button(0, isDown: false, clickCount: 1, at: before))
    }

    func testSilenceReleasesWithinHalfASecond() {
        enter(at: 1); hold(at: 1)
        _ = receive(.alive, at: 2)
        XCTAssertFalse(p.tick(pointer: pointer, at: 2.39).contains { if case .post = $0 { true } else { false } })
        XCTAssertTrue(p.isControlled)
        assertReleased(p.tick(pointer: pointer, at: 2.41), "silence")
        // The Mac may only have been slow. It hears nothing now, gives up control and has to begin again.
        XCTAssertNil(receive(.move(dx: 1, dy: 0), at: 2.5))
        XCTAssertEqual(p.tick(pointer: pointer, at: 3), [])
    }

    func testAliveOnlyWhileControlled() {
        XCTAssertEqual(p.tick(pointer: pointer, at: 0), [])
        enter(at: 1)
        var sent = 0
        for tick in 1 ... 20 {
            let time = 1 + Double(tick) * 0.05
            _ = receive(.alive, at: time)
            sent += p.tick(pointer: pointer, at: time).filter { $0 == .answer(.alive) }.count
        }
        XCTAssertTrue((9 ... 11).contains(sent), "\(sent)")
    }

    /// A key that is played is what somebody types.
    func testPlayedKeysAreInNoText() {
        let played = Played(.key(0, isDown: true, isRepeat: false), flags: 0)
        for text in ["\(played)", "\(played.what)", "\(InputPlayback.Action.post(played))", String(reflecting: played)] {
            XCTAssertFalse(text.contains("0"), text)
        }
        var dumped = ""
        dump([InputPlayback.Action.post(played)], to: &dumped)
        XCTAssertFalse(dumped.contains("isDown"), dumped)
    }

    // MARK: Gestures

    private func gesture(_ kind: GestureKind, _ phase: GesturePhase, _ amount: Double = 0) -> GestureStep {
        GestureStep(kind: kind, phase: phase, amount: amount, velocityX: 0, velocityY: 0)
    }

    private func gestures(_ actions: [InputPlayback.Action]?) -> [GestureStep] {
        (actions ?? []).compactMap { if case .gesture(let step, _, _) = $0 { step } else { nil } }
    }

    func testGesturesArePlayedAtThePointer() {
        enter()
        _ = receive(.move(dx: 100, dy: -20))
        _ = receive(key(Self.shift, true))
        for step in [gesture(.magnify, .began), gesture(.magnify, .changed, 0.1), gesture(.magnify, .ended), gesture(.smartMagnify, .none)] {
            XCTAssertEqual(receive(.gesture(step)), [.gesture(step, at: pointer, flags: ModifierKeys.flags(for: [Self.shift]))])
        }
        XCTAssertEqual(pointer, CGPoint(x: 100, y: 700))
    }

    func testAGestureKeepsTheScreenAwake() {
        enter()
        _ = receive(.alive, at: 0.3)
        XCTAssertEqual(receive(.gesture(gesture(.magnify, .began)), at: 31)?.first, .declareUse)
    }

    func testHalfAGestureIsNotPlayed() {
        enter()
        XCTAssertEqual(receive(.gesture(gesture(.swipeSideways, .changed, 0.5))), [])
        XCTAssertEqual(receive(.gesture(gesture(.swipeSideways, .ended, 0.5))), [])
        XCTAssertNil({ var fresh = InputPlayback(); return fresh.receive(.gesture(gesture(.magnify, .began)), pointer: .zero, at: 0) }())
    }

    func testEveryEndCancelsTheOpenGesture() {
        let cancelled = gesture(.swipeSideways, .cancelled, 0.4)
        func open() {
            enter()
            _ = receive(.gesture(gesture(.swipeSideways, .began)))
            _ = receive(.gesture(gesture(.swipeSideways, .changed, 0.4)))
        }
        open()
        XCTAssertEqual(gestures(receive(.releaseAll)), [cancelled])
        open()
        XCTAssertEqual(gestures(p.end(pointer: pointer)), [cancelled])
        XCTAssertEqual(gestures(p.end(pointer: pointer)), [], "once")
        open()
        XCTAssertEqual(gestures(p.tick(pointer: pointer, at: 1)), [cancelled], "silence")
        XCTAssertFalse(p.isControlled)
        open()
        XCTAssertEqual(gestures(receive(.enter(edge: .right, position: 0.5))), [cancelled], "control begins again")
        XCTAssertEqual(receive(.gesture(gesture(.swipeSideways, .changed, 0.5))), [], "the rest of the old one")
    }

    func testWhichGestureIsOpen() {
        enter()
        XCTAssertNil(p.openGesture)
        _ = receive(.gesture(gesture(.swipeSideways, .began)))
        XCTAssertEqual(p.openGesture, .swipeSideways)
        _ = receive(.releaseAll)
        XCTAssertNil(p.openGesture)
    }

    func testAFinishedGestureIsNotCancelledAgain() {
        enter()
        for step in [gesture(.swipeSideways, .began), gesture(.swipeSideways, .cancelled, 0.4)] { _ = receive(.gesture(step)) }
        XCTAssertEqual(receive(.releaseAll), [])
    }
}
