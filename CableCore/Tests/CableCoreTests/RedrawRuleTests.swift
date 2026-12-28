import XCTest
import CableCore

final class RedrawRuleTests: XCTestCase {
    /// With the screen off every draw is lost, and this must not go on without end.
    func testNewestFrameIsRepeatedOnlyAFewTimes() {
        var rule = RedrawRule()
        let answers = (0 ..< 10).map { _ in rule.repeatsSoon(7, newest: 7) }
        XCTAssertEqual(answers, [true, true, true] + [Bool](repeating: false, count: 7))
    }

    func testFrameWithANewerOneIsNotRepeated() {
        var rule = RedrawRule()
        XCTAssertFalse(rule.repeatsSoon(7, newest: 8))
        XCTAssertTrue(rule.repeatsSoon(8, newest: 8))
    }

    func testANewFrameStartsAgain() {
        var rule = RedrawRule()
        for _ in 0 ..< 5 { _ = rule.repeatsSoon(1, newest: 1) }
        XCTAssertTrue(rule.repeatsSoon(2, newest: 2))
        XCTAssertFalse(rule.repeatsSoon(1, newest: 2))
        XCTAssertEqual((0 ..< 3).map { _ in rule.repeatsSoon(2, newest: 2) }, [true, true, false])
    }
}
