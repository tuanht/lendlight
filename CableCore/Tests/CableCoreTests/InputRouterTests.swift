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
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: false)), .toMac)
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .toIMac)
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
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .swallow)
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
        XCTAssertEqual(r.handle(.key(Self.a, isDown: true)), .swallow)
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

    // MARK: Switching

    /// Its press ended control, so neither Mac saw it.
    func testTheShortcutsOwnKeyIsSwallowed() {
        var r = controlling()
        XCTAssertEqual(r.handle(.switchShortcut), .end)
        XCTAssertEqual(r.handle(.switchShortcut), .swallow, "still held")
        XCTAssertEqual(r.handle(.key(Self.k, isDown: true)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: false)), .swallow)
        XCTAssertEqual(r.handle(.key(Self.k, isDown: true)), .toMac)
        XCTAssertEqual(r.handle(.switchShortcut), .toMac)
    }

    /// The MacBook saw K go down when it switched over.
    func testTheShortcutHeldSinceSwitchingOver() {
        var r = controlling(held: [Self.k, Self.command])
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
}
