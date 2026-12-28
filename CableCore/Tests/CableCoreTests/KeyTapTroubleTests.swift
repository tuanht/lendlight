import CableCore
import XCTest

final class KeyTapTroubleTests: XCTestCase {
    func testAFewAreNormal() {
        var trouble = KeyTapTrouble()
        XCTAssertTrue(trouble.mayWatch(at: 100))
        XCTAssertTrue(trouble.disabled(at: 100))
        XCTAssertTrue(trouble.disabled(at: 101))
        XCTAssertTrue(trouble.mayWatch(at: 101))
    }

    func testTheThirdInTenSecondsEndsItForAMinute() {
        var trouble = KeyTapTrouble()
        _ = trouble.disabled(at: 100)
        _ = trouble.disabled(at: 105)
        XCTAssertFalse(trouble.disabled(at: 109))
        XCTAssertFalse(trouble.mayWatch(at: 109))
        XCTAssertFalse(trouble.mayWatch(at: 168))
        XCTAssertTrue(trouble.mayWatch(at: 169))
        // It starts to count anew.
        XCTAssertTrue(trouble.disabled(at: 169))
    }

    func testRareOnesNeverEndIt() {
        var trouble = KeyTapTrouble()
        for i in 0 ..< 50 { XCTAssertTrue(trouble.disabled(at: 100 + Double(i) * 6)) }
    }
}
