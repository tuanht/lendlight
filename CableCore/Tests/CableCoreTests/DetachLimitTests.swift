import XCTest
import CableCore

final class DetachLimitTests: XCTestCase {
    func testAllowsFiveInARow() {
        var limit = DetachLimit()
        for time in 0 ..< 5 { XCTAssertTrue(limit.allowsDetach(at: Double(time))) }
        XCTAssertFalse(limit.allowsDetach(at: 5))
    }

    func testStartsAgainAfterFiveQuietSeconds() {
        var limit = DetachLimit()
        for _ in 0 ..< 5 { XCTAssertTrue(limit.allowsDetach(at: 10)) }
        XCTAssertFalse(limit.allowsDetach(at: 14.9))
        // The refused try was not quiet either.
        XCTAssertFalse(limit.allowsDetach(at: 19.8))
        for _ in 0 ..< 5 { XCTAssertTrue(limit.allowsDetach(at: 24.8)) }
        XCTAssertFalse(limit.allowsDetach(at: 24.8))
    }
}
