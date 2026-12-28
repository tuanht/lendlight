import CableCore
import XCTest

final class SilenceTests: XCTestCase {
    func testThreeSecondsWithoutAWordAreTooLong() {
        let silence = Silence(from: 10)
        XCTAssertFalse(silence.isTooLong(at: 10))
        XCTAssertFalse(silence.isTooLong(at: 12.9))
        XCTAssertTrue(silence.isTooLong(at: 13))
    }

    func testAnythingHeardStartsAgain() {
        var silence = Silence(from: 0)
        silence.heard(at: 2.5)
        XCTAssertFalse(silence.isTooLong(at: 5.4))
        XCTAssertTrue(silence.isTooLong(at: 5.5))
    }

    /// One late heartbeat must not end a connection.
    func testTwoHeartbeatsFitIntoThePatience() {
        XCTAssertLessThan(2 * Silence.heartbeatInterval, Silence.patience)
    }
}
