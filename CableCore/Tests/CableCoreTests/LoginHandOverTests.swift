import CableCore
import XCTest

final class LoginHandOverTests: XCTestCase {
    func testTurnsOffOnceTheNewCopyIsReady() {
        var handOver = LoginHandOver()
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertEqual(handOver.turnOff(updateWaits: false), .startCopy)
        XCTAssertTrue(handOver.isTurningOff)
        XCTAssertTrue(handOver.finish(hasNewCopy: true))
        XCTAssertFalse(handOver.isTurningOff)
    }

    func testStaysOnWithoutANewCopy() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff(updateWaits: false)
        XCTAssertFalse(handOver.finish(hasNewCopy: false))
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertEqual(handOver.turnOff(updateWaits: false), .startCopy, "the next click tries again")
    }

    func testTurningOnMeanwhileWins() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff(updateWaits: false)
        XCTAssertFalse(handOver.turnOn(), "macOS still has it on")
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertFalse(handOver.finish(hasNewCopy: true))
    }

    func testTheLastOfManyClicksWins() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff(updateWaits: false)
        _ = handOver.turnOn()
        XCTAssertEqual(handOver.turnOff(updateWaits: false), .wait, "a second copy is already on its way")
        XCTAssertTrue(handOver.isTurningOff)
        XCTAssertTrue(handOver.finish(hasNewCopy: true))
    }

    func testTurningOnWithoutAHandOverChangesNothing() {
        var handOver = LoginHandOver()
        XCTAssertTrue(handOver.turnOn())
        XCTAssertEqual(handOver.turnOff(updateWaits: false), .startCopy)
    }

    /// Sparkle replaces the app when this copy quits, and the new copy would already run then.
    func testUpdatesBeforeTurningOff() {
        var handOver = LoginHandOver()
        XCTAssertEqual(handOver.turnOff(updateWaits: true), .updateFirst)
        XCTAssertFalse(handOver.isTurningOff, "no new copy is on its way")
        XCTAssertEqual(handOver.turnOff(updateWaits: true), .updateFirst, "the next click tries again")
        XCTAssertEqual(handOver.turnOff(updateWaits: false), .startCopy)
    }
}
