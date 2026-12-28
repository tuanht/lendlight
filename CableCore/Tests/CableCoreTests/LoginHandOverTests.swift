import CableCore
import XCTest

final class LoginHandOverTests: XCTestCase {
    func testTurnsOffOnceTheNewCopyIsReady() {
        var handOver = LoginHandOver()
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertTrue(handOver.turnOff())
        XCTAssertTrue(handOver.isTurningOff)
        XCTAssertTrue(handOver.finish(hasNewCopy: true))
        XCTAssertFalse(handOver.isTurningOff)
    }

    func testStaysOnWithoutANewCopy() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff()
        XCTAssertFalse(handOver.finish(hasNewCopy: false))
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertTrue(handOver.turnOff(), "the next click tries again")
    }

    func testTurningOnMeanwhileWins() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff()
        XCTAssertFalse(handOver.turnOn(), "macOS still has it on")
        XCTAssertFalse(handOver.isTurningOff)
        XCTAssertFalse(handOver.finish(hasNewCopy: true))
    }

    func testTheLastOfManyClicksWins() {
        var handOver = LoginHandOver()
        _ = handOver.turnOff()
        _ = handOver.turnOn()
        XCTAssertFalse(handOver.turnOff(), "a second copy is already on its way")
        XCTAssertTrue(handOver.isTurningOff)
        XCTAssertTrue(handOver.finish(hasNewCopy: true))
    }

    func testTurningOnWithoutAHandOverChangesNothing() {
        var handOver = LoginHandOver()
        XCTAssertTrue(handOver.turnOn())
        XCTAssertTrue(handOver.turnOff())
    }
}
