import CableCore
import XCTest

final class BrightnessKeyRouterTests: XCTestCase {
    func testPressOnTheIMacIsSwallowedToTheEnd() {
        var r = BrightnessKeyRouter()
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true), .step(count: 1, fine: false))
        XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .none, pointerOnIMac: false), .step(count: 1, fine: false))
        XCTAssertEqual(r.keyUp(.up), .swallow)
    }

    func testPressOnTheMacBookPassesToTheEnd() {
        var r = BrightnessKeyRouter()
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: false), .passFromMacBook)
        XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .none, pointerOnIMac: true), .passFromMacBook)
        XCTAssertEqual(r.keyUp(.up), .pass)
    }

    func testDownIsAStepDown() {
        var r = BrightnessKeyRouter()
        XCTAssertEqual(r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: true), .step(count: -1, fine: false))
    }

    func testShiftOptionIsAFineStep() {
        var r = BrightnessKeyRouter()
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .shiftOption, pointerOnIMac: true), .step(count: 1, fine: true))
        XCTAssertEqual(r.keyUp(.up), .swallow)
        XCTAssertEqual(r.keyDown(.down, isRepeat: false, modifiers: .shiftOption, pointerOnIMac: true), .step(count: -1, fine: true))
        XCTAssertEqual(r.keyUp(.down), .swallow)
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .shiftOption, pointerOnIMac: false), .passFromMacBook)
    }

    /// macOS uses Option or Control with these keys for other things.
    func testOtherModifiersPass() {
        for pointerOnIMac in [true, false] {
            var r = BrightnessKeyRouter()
            XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .other, pointerOnIMac: pointerOnIMac), .pass)
            XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .other, pointerOnIMac: pointerOnIMac), .pass)
            XCTAssertEqual(r.keyUp(.up), .pass)
        }
    }

    /// macOS must not see the middle of a press whose start it never saw.
    func testAModifierDuringAPressOnTheIMacPassesNothing() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .other, pointerOnIMac: true), .swallow)
        XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .shiftOption, pointerOnIMac: true), .step(count: 1, fine: true))
        XCTAssertEqual(r.keyUp(.up), .swallow)
    }

    func testTheKeysAreIndependent() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        XCTAssertEqual(r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: false), .passFromMacBook)
        XCTAssertEqual(r.keyUp(.down), .pass)
        XCTAssertEqual(r.keyUp(.up), .swallow)
    }

    /// The capture can start while a key is held.
    func testAPressThatBeganUnseenPasses() {
        var r = BrightnessKeyRouter()
        XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .none, pointerOnIMac: true), .passFromMacBook)
        XCTAssertEqual(r.keyUp(.up), .pass)
    }

    func testAMissedKeyUpDoesNotHoldTheNextPress() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: false), .passFromMacBook)
        XCTAssertEqual(r.keyUp(.up), .pass)
    }

    // MARK: Stopping in the middle of a press

    /// macOS would otherwise dim the MacBook until the key is let go.
    func testAHeldKeyIsSwallowedToTheEndWithoutSteps() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        r.stop(at: 100)
        XCTAssertFalse(r.isDone(at: 100))
        XCTAssertEqual(r.keyDown(.down, isRepeat: true, modifiers: .none, pointerOnIMac: true), .swallow)
        XCTAssertFalse(r.isDone(at: 101))
        XCTAssertEqual(r.keyUp(.down), .swallow)
        XCTAssertTrue(r.isDone(at: 101))
    }

    func testStoppingWaitsAtMostThreeSeconds() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        r.stop(at: 100)
        // Stopping again doesn't start the time again.
        r.stop(at: 102)
        XCTAssertFalse(r.isDone(at: 102.9))
        XCTAssertTrue(r.isDone(at: 103))
    }

    func testStoppingWithoutAHeldKeyIsDoneAtOnce() {
        var r = BrightnessKeyRouter()
        XCTAssertFalse(r.isDone(at: 100))
        _ = r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: false)
        r.stop(at: 100)
        XCTAssertTrue(r.isDone(at: 100))
        XCTAssertEqual(r.keyDown(.down, isRepeat: true, modifiers: .none, pointerOnIMac: false), .passFromMacBook)
    }

    func testANewPressWhileStoppingPasses() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        r.stop(at: 100)
        XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true), .passFromMacBook)
        XCTAssertEqual(r.keyUp(.up), .pass)
        XCTAssertEqual(r.keyUp(.down), .swallow)
        XCTAssertTrue(r.isDone(at: 100))
    }

    func testAConnectionThatComesBackGetsTheHeldKeyAgain() {
        var r = BrightnessKeyRouter()
        _ = r.keyDown(.down, isRepeat: false, modifiers: .none, pointerOnIMac: true)
        r.stop(at: 100)
        r.start()
        XCTAssertFalse(r.isDone(at: 200))
        XCTAssertEqual(r.keyDown(.down, isRepeat: true, modifiers: .none, pointerOnIMac: true), .step(count: -1, fine: false))
        XCTAssertEqual(r.keyUp(.down), .swallow)
    }
}
