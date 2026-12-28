import CableCore
import XCTest

final class DeclinedKeysTests: XCTestCase {
    private let mac = Data(repeating: 1, count: 32), other = Data(repeating: 2, count: 32)

    func testADeclinedKeyIsNotAskedAboutForFiveSeconds() {
        var keys = DeclinedKeys()
        XCTAssertFalse(keys.contains(mac, at: 0))
        keys.add(mac, at: 100)
        XCTAssertTrue(keys.contains(mac, at: 100))
        XCTAssertTrue(keys.contains(mac, at: 104.9))
        XCTAssertFalse(keys.contains(mac, at: 105))
    }

    func testOtherKeysAreAskedAbout() {
        var keys = DeclinedKeys()
        keys.add(mac, at: 0)
        XCTAssertFalse(keys.contains(other, at: 1))
        keys.add(other, at: 3)
        XCTAssertTrue(keys.contains(mac, at: 4))
        XCTAssertFalse(keys.contains(mac, at: 6))
        XCTAssertTrue(keys.contains(other, at: 6))
    }

    /// A try within the 5 seconds is refused as declined too. That must not keep the user from a second click for good.
    func testARefusalWithoutAQuestionDoesNotStartTheTimeAgain() {
        var keys = DeclinedKeys()
        for time in 0 ... 4 { keys.add(mac, at: Double(time)) }
        XCTAssertFalse(keys.contains(mac, at: 5))
        keys.add(mac, at: 6)
        XCTAssertTrue(keys.contains(mac, at: 10.9))
    }
}
