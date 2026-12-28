import CableCore
import XCTest

final class BarRevealTests: XCTestCase {
    private var reveal = BarReveal()

    func testBumpDoesNotReveal() {
        XCTAssertFalse(reveal.moved(by: 15, at: 0))
        XCTAssertFalse(reveal.moved(by: 4, at: 0.1))
    }

    func testRealMovementReveals() {
        XCTAssertFalse(reveal.moved(by: 15, at: 0))
        XCTAssertTrue(reveal.moved(by: 6, at: 0.4))
    }

    func testOldMovementDoesNotCount() {
        XCTAssertFalse(reveal.moved(by: 15, at: 0))
        XCTAssertFalse(reveal.moved(by: 15, at: 0.6))
    }

    func testExactly20PointsAreNotEnough() {
        XCTAssertFalse(reveal.moved(by: 20, at: 0))
        XCTAssertTrue(reveal.moved(by: 0.5, at: 0.5))
    }
}
