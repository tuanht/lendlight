import CableCore
import XCTest

final class InputRouterTests: XCTestCase {
    private static let a: UInt32 = 0x070004, b: UInt32 = 0x070005, k: UInt32 = 0x07000E, command: UInt32 = 0x0700E3

    private func controlling(held: Set<UInt32> = [], buttons: Set<UInt8> = []) -> InputRouter {
        var r = InputRouter()
        r.begin(held: held, buttons: buttons)
        return r
    }

    func testEverythingStaysHereWithoutControl() {
        var r = InputRouter()
        XCTAssertFalse(r.isControlling)
        for event in [.move, .button(0, isDown: true), .button(0, isDown: false), .key(Self.a, isDown: true),
                      .key(Self.a, isDown: false), .scroll(phase: .began, momentum: .none),
                      .scroll(phase: .none, momentum: .none), .switchShortcut] as [InputRouter.Captured] {
            XCTAssertEqual(r.handle(event), .toMac, "\(event)")
        }
        XCTAssertFalse(r.isControlling)
    }

    func testEverythingGoesOverWithControl() {
        var r = controlling()
        XCTAssertTrue(r.isControlling)
        for event in [.move, .button(0, isDown: true), .button(0, isDown: false), .key(Self.a, isDown: true),
                      .key(Self.a, isDown: true), .key(Self.a, isDown: false), .scroll(phase: .began, momentum: .none),
                      .scroll(phase: .none, momentum: .none)] as [InputRouter.Captured] {
            XCTAssertEqual(r.handle(event), .toIMac, "\(event)")
        }
    }

    // MARK: Keys and buttons

    func testHeldCommandIsReleasedWhereItWasPressed() {
        var r = InputRouter()
        r.begin(held: [0x0700E3], buttons: [])
        XCTAssertEqual(r.handle(.key(0x0700E3, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.key(0x070004, isDown: true)), .toIMac)
    }

    func testAButtonHeldWhileSwitchingOver() {
        var r = controlling(buttons: [0])
        XCTAssertEqual(r.handle(.button(1, isDown: true)), .toIMac)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.button(0, isDown: true)), .toIMac)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .toIMac)
    }

    /// The MacBook gets no key, and the iMac would never see the release.
    func testRepeatsOfAKeyHeldWhileSwitchingOverGoNowhere() {
        var r = controlling(held: [Self.a])
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true, isRepeat: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true, isRepeat: true)), .toIMac)
    }

    /// `begin` may just have missed the press.
    func testARepeatWithoutAPressGoesNowhere() {
        var r = controlling()
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true, isRepeat: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)
    }

    /// `begin` may just have missed it.
    func testAReleaseWithoutAPressStaysHere() {
        var r = controlling()
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .toMac)
    }

    func testKeyHeldWhileSwitchingBackIsSwallowed() {
        var r = controlling()
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertFalse(r.isControlling)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toMac)
    }

    /// Otherwise the MacBook would type the rest of a key held on the iMac.
    func testRepeatsAfterSwitchingBackAreSwallowed() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.switchShortcut)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true, isRepeat: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)
    }

    func testAButtonHeldWhileSwitchingBack() {
        var r = controlling()
        _ = r.handle(.button(0, isDown: true)); _ = r.handle(.switchShortcut)
        XCTAssertEqual(r.handle(.move), .toMac)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.button(0, isDown: true)), .toMac)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .toMac)
    }

    func testHeldOnBothSides() {
        var r = controlling(held: [Self.command], buttons: [1])
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.button(0, isDown: true))
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertEqual(r.handle(.key(Self.command, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.button(1, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .swallow)
    }

    /// The iMac released it when control ended, and the MacBook never saw it go down.
    func testAKeyHeldThroughBothSwitches() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.button(0, isDown: true)); _ = r.handle(.switchShortcut)
        r.begin(held: [Self.a, Self.command], buttons: [0])
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true, isRepeat: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.command, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
    }

    /// A release that nobody reported must not cost the next press.
    func testAMissedReleaseDoesNotHoldTheNextPress() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.switchShortcut)
        r.begin(held: [], buttons: [])
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
    }

    /// Only a repeat belongs to the press before it, on either Mac.
    func testANewPressForgetsAStaleOne() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.switchShortcut)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)

        r = controlling(held: [Self.a])
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toIMac)
    }

    // MARK: Left over

    func testLeftOverUntilTheLastRelease() {
        var r = controlling(held: [Self.command])
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.button(0, isDown: true))
        XCTAssertFalse(r.hasLeftOverPresses, "nothing is left over while controlling")
        r.lost()
        XCTAssertTrue(r.hasLeftOverPresses)
        _ = r.handle(.key(Self.a, isDown: false))
        XCTAssertTrue(r.hasLeftOverPresses)
        _ = r.handle(.button(0, isDown: false))
        XCTAssertFalse(r.hasLeftOverPresses, "Command is the MacBook's own")

        r = controlling()
        _ = r.handle(.switchShortcut)
        XCTAssertTrue(r.hasLeftOverPresses, "K")
        _ = r.handle(.key(Self.k, isDown: false))
        XCTAssertFalse(r.hasLeftOverPresses)
    }

    /// The tap stopped before the releases, and the user pressed the same keys again on the MacBook.
    func testKeysPressedAgainAfterMissedEventsAreReleasedOnTheMacBook() {
        let shortcut: [UInt32] = [0x0700E0, 0x0700E2, Self.command, Self.k]
        for endsByShortcut in [true, false] {
            var r = controlling()
            for key in shortcut.dropLast() { XCTAssertEqual(r.handle(.key(key, isDown: true)), .toIMac) }
            if endsByShortcut { XCTAssertEqual(r.handle(.switchShortcut), .end) } else { r.lost() }
            r.eventsMissed()
            XCTAssertFalse(r.hasLeftOverPresses)
            r.begin(held: Set(shortcut), buttons: [])
            for key in shortcut { XCTAssertEqual(r.handle(.key(key, isDown: false)), .toMac, "\(key)") }
        }
    }

    func testMissedEventsEndControl() {
        var r = controlling(held: [Self.command], buttons: [1])
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.button(0, isDown: true))
        _ = r.handle(.scroll(phase: .began, momentum: .none))
        r.eventsMissed()
        XCTAssertFalse(r.isControlling)
        XCTAssertFalse(r.hasLeftOverPresses)
        XCTAssertFalse(r.hasLeftOverScroll)
        XCTAssertTrue(r.endedDuringScroll, "the iMac still needs to hear of it")
        for event in [.key(Self.a, isDown: true, isRepeat: true), .key(Self.a, isDown: false), .button(0, isDown: false),
                      .scroll(phase: .none, momentum: .changed)] as [InputRouter.Captured] {
            XCTAssertEqual(r.handle(event), .toMac, "\(event)")
        }
    }

    func testMissedEventsForgetALeftOverScroll() {
        var r = controlling()
        _ = r.handle(.scroll(phase: .began, momentum: .none)); _ = r.handle(.switchShortcut)
        XCTAssertTrue(r.hasLeftOverScroll)
        r.eventsMissed()
        XCTAssertFalse(r.hasLeftOverScroll)
        XCTAssertTrue(r.endedDuringScroll)
        r.begin(held: [], buttons: [])
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .toMac)
    }

    /// Fingers that are lifted can still give momentum, or nothing more. So only the scroll stays open.
    func testALiftedScrollStaysLeftOverApartFromTheKeys() {
        var r = controlling()
        _ = r.handle(.scroll(phase: .began, momentum: .none)); _ = r.handle(.scroll(phase: .ended, momentum: .none))
        r.lost()
        XCTAssertTrue(r.hasLeftOverScroll)
        XCTAssertFalse(r.hasLeftOverPresses)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .began)), .swallow)
        XCTAssertTrue(r.hasLeftOverScroll)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .ended)), .swallow)
        XCTAssertFalse(r.hasLeftOverScroll)
    }

    func testWhetherAScrollWasUnfinished() {
        typealias Step = (GesturePhase, GesturePhase)
        let cases: [([Step], Bool)] = [
            ([], false), ([(.none, .none)], false), ([(.none, .changed)], false),
            ([(.mayBegin, .none)], true), ([(.began, .none), (.changed, .none)], true),
            ([(.began, .none), (.ended, .none)], false), ([(.began, .none), (.cancelled, .none)], false),
            ([(.began, .none), (.ended, .none), (.none, .began)], true),
            ([(.began, .none), (.ended, .none), (.none, .changed), (.none, .ended)], false),
        ]
        for (steps, isUnfinished) in cases {
            for endsByShortcut in [true, false] {
                var r = controlling()
                for (phase, momentum) in steps { _ = r.handle(.scroll(phase: phase, momentum: momentum)) }
                XCTAssertFalse(r.endedDuringScroll)
                if endsByShortcut { _ = r.handle(.switchShortcut) } else { r.lost() }
                XCTAssertEqual(r.endedDuringScroll, isUnfinished, "\(steps)")
                r.lost()
                XCTAssertEqual(r.endedDuringScroll, isUnfinished, "\(steps), lost again")
                // The iMac got `cancelled`, so the same scroll doesn't count again.
                r.begin(held: [], buttons: [])
                r.lost()
                XCTAssertFalse(r.endedDuringScroll, "\(steps)")
            }
        }
    }

    // MARK: Switching

    /// Its press ended control, so neither Mac saw it.
    func testTheShortcutsOwnKeyIsSwallowed() {
        var r = controlling()
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: true, isRepeat: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: true)), .toMac)
        XCTAssertEqual(r.handle(.switchShortcut), .toMac)
    }

    /// Its release was missed, and the shortcut must still work.
    func testTheShortcutPressedAgainForgetsAStaleKey() {
        var r = controlling()
        _ = r.handle(.switchShortcut)
        XCTAssertEqual(r.handle(.switchShortcut), .toMac)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: false)), .toMac)
    }

    /// The MacBook saw K go down when it switched over.
    func testTheShortcutHeldSinceSwitchingOver() {
        var r = controlling(held: [Self.k, Self.command])
        XCTAssertEqual(r.handle(.key(Self.k, isDown: true, isRepeat: true)), .swallow)
        XCTAssertTrue(r.isControlling)
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: false)), .toMac)
    }

    func testASecondBeginChangesNothing() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true))
        r.begin(held: [Self.a], buttons: [])
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toIMac)
    }

    func testLostConnectionGivesTheKeyboardBack() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true))
        r.lost()
        XCTAssertFalse(r.isControlling)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.b, isDown: true)), .toMac)
    }

    func testLostTwice() {
        var r = controlling()
        _ = r.handle(.key(Self.a, isDown: true)); _ = r.handle(.button(0, isDown: true))
        _ = r.handle(.scroll(phase: .began, momentum: .none))
        r.lost()
        r.lost()
        XCTAssertFalse(r.isControlling)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.button(0, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .swallow)
    }

    func testLostWithoutControl() {
        var r = InputRouter()
        r.lost()
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toMac)
        XCTAssertEqual(r.handle(.scroll(phase: .changed, momentum: .none)), .toMac)
    }

    // MARK: Scrolling

    func testMomentumDoesNotFollowBack() {
        var r = controlling()
        XCTAssertEqual(r.handle(.scroll(phase: .began, momentum: .none)), .toIMac)
        XCTAssertEqual(r.handle(.scroll(phase: .ended, momentum: .none)), .toIMac)
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .began)), .swallow)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .swallow)
        XCTAssertEqual(r.handle(.scroll(phase: .began, momentum: .none)), .toMac)
        XCTAssertEqual(r.handle(.scroll(phase: .changed, momentum: .none)), .toMac)
    }

    func testMacBookMomentumDoesNotCross() {
        var r = controlling()
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .began)), .toMac)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .toMac)
        XCTAssertEqual(r.handle(.scroll(phase: .began, momentum: .none)), .toIMac)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .toIMac)
    }

    /// Resting two fingers already starts a scroll.
    func testRestingFingersStartAScroll() {
        var r = controlling()
        XCTAssertEqual(r.handle(.scroll(phase: .mayBegin, momentum: .none)), .toIMac)
        XCTAssertEqual(r.handle(.scroll(phase: .cancelled, momentum: .none)), .toIMac)
    }

    func testACancelledScrollIsOver() {
        var r = controlling()
        _ = r.handle(.scroll(phase: .began, momentum: .none))
        XCTAssertEqual(r.handle(.scroll(phase: .cancelled, momentum: .none)), .toIMac)
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        // Nothing of it is left over, so this belongs to a scroll that began here unseen.
        r.begin(held: [], buttons: [])
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .toMac)
    }

    func testALeftOverScrollEndsWithItsLastStep() {
        for (phase, momentum) in [(GesturePhase.cancelled, GesturePhase.none), (.none, .ended), (.none, .cancelled)] {
            var r = controlling()
            _ = r.handle(.scroll(phase: .began, momentum: .none)); _ = r.handle(.switchShortcut)
            XCTAssertEqual(r.handle(.scroll(phase: phase, momentum: momentum)), .swallow)
            r.begin(held: [], buttons: [])
            XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .toMac)
        }
    }

    /// The iMac got `cancelled`, so the rest must not reach it after switching over again.
    func testALeftOverScrollStaysAwayFromTheIMac() {
        var r = controlling()
        _ = r.handle(.scroll(phase: .began, momentum: .none)); _ = r.handle(.switchShortcut)
        r.begin(held: [], buttons: [])
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .swallow)
        XCTAssertEqual(r.handle(.scroll(phase: .began, momentum: .none)), .toIMac)
    }

    /// A mouse wheel has no phases, so each step stands alone.
    func testWheelStepsFollowTheControl() {
        var r = controlling()
        _ = r.handle(.scroll(phase: .began, momentum: .none))
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .none)), .toIMac)
        _ = r.handle(.switchShortcut)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .none)), .toMac)
        XCTAssertEqual(r.handle(.scroll(phase: .none, momentum: .changed)), .swallow, "the trackpad's scroll goes on")
    }

    // MARK: Gestures

    private func controlling(_ gestures: Set<GestureKind>) -> InputRouter {
        var r = InputRouter()
        r.begin(held: [], buttons: [], gestures: gestures)
        return r
    }

    func testAGestureStaysWhereItBegan() {
        var r = InputRouter()
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .began)), .toMac)
        r.begin(held: [], buttons: [], gestures: [.swipeSideways, .magnify])
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .changed)), .toMac)
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .ended)), .toMac)
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .began)), .toIMac)
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .ended)), .toIMac)
        XCTAssertEqual(r.handle(.gesture(.magnify, .changed)), .toMac, "its beginning was before the tap")
    }

    func testAGestureThatIsNotSharedStaysHere() {
        var r = controlling([.magnify])
        for phase in [GesturePhase.began, .changed, .ended] { XCTAssertEqual(r.handle(.gesture(.rotate, phase)), .toMac) }
        XCTAssertEqual(r.handle(.gesture(.smartMagnify, .none)), .toMac)
        var all = controlling([.smartMagnify])
        XCTAssertEqual(all.handle(.gesture(.smartMagnify, .none)), .toIMac)
        all.lost()
        XCTAssertFalse(all.hasLeftOverGesture)
        XCTAssertEqual(all.handle(.gesture(.smartMagnify, .none)), .toMac)
    }

    func testTheRestOfAGestureReachesNeitherMac() {
        for end in [GesturePhase.ended, .cancelled] {
            var r = controlling([.swipeSideways])
            XCTAssertEqual(r.handle(.gesture(.swipeSideways, .began)), .toIMac)
            XCTAssertEqual(r.handle(.switchShortcut), .end)
            XCTAssertTrue(r.hasLeftOverGesture)
            XCTAssertEqual(r.handle(.gesture(.swipeSideways, .changed)), .swallow)
            XCTAssertEqual(r.handle(.gesture(.swipeSideways, end)), .swallow)
            XCTAssertFalse(r.hasLeftOverGesture)
            XCTAssertEqual(r.handle(.gesture(.swipeSideways, .began)), .toMac)
        }
    }

    func testALeftOverGestureStaysAwayFromTheIMacToo() {
        var r = controlling([.swipeSideways])
        _ = r.handle(.gesture(.swipeSideways, .began))
        r.lost()
        r.begin(held: [], buttons: [], gestures: [.swipeSideways])
        XCTAssertFalse(r.hasLeftOverGesture, "nobody waits for it while controlling")
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .changed)), .swallow)
        XCTAssertEqual(r.handle(.gesture(.swipeSideways, .began)), .toIMac)
    }

    func testMissedEventsForgetAGesture() {
        var r = controlling([.magnify])
        _ = r.handle(.gesture(.magnify, .began))
        r.eventsMissed()
        XCTAssertFalse(r.hasLeftOverGesture)
        XCTAssertEqual(r.handle(.gesture(.magnify, .changed)), .toMac)
    }

    /// macOS sends more events around a gesture than those that can be read.
    func testWhatBelongsToAGestureGoesWithIt() {
        var r = controlling([.magnify])
        XCTAssertEqual(r.handle(.gesturePart), .toMac)
        _ = r.handle(.gesture(.rotate, .began))
        XCTAssertEqual(r.handle(.gesturePart), .toMac)
        _ = r.handle(.gesture(.rotate, .ended))
        _ = r.handle(.gesture(.magnify, .began))
        XCTAssertEqual(r.handle(.gesturePart), .swallow)
        r.lost()
        XCTAssertEqual(r.handle(.gesturePart), .swallow)
        _ = r.handle(.gesture(.magnify, .ended))
        XCTAssertEqual(r.handle(.gesturePart), .toMac)
    }
}
