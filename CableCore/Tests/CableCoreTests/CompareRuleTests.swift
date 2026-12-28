import XCTest
import CableCore

final class CompareRuleTests: XCTestCase {
    private let all = IndexSet(integersIn: 0 ..< 3600)

    /// A rule that has seen enough motion.
    private func inFullMotion() -> CompareRule {
        var rule = CompareRule()
        for _ in 0 ..< CompareRule.patience { rule.compared(3600, of: 3600, changed: 3600) }
        return rule
    }

    func testComparesAllUntilMotionLasts() {
        var rule = CompareRule()
        for _ in 0 ..< CompareRule.patience {
            XCTAssertEqual(rule.tilesToCompare(of: all), all)
            rule.compared(3600, of: 3600, changed: 3500)
        }
        XCTAssertLessThan(rule.tilesToCompare(of: all).count, 3600 / 10)
    }

    func testOneCalmFrameStartsTheCountAgain() {
        var rule = CompareRule()
        for _ in 0 ..< 10 {
            for _ in 1 ..< CompareRule.patience { rule.compared(3600, of: 3600, changed: 3600) }
            rule.compared(3600, of: 3600, changed: 3000)
            XCTAssertEqual(rule.tilesToCompare(of: all), all)
        }
    }

    /// The same tiles each time, because only those have a copy to compare with.
    func testSampleStaysTheSameAndIsSpread() {
        let rule = inFullMotion(), sample = rule.tilesToCompare(of: all)
        XCTAssertEqual(rule.tilesToCompare(of: all), sample)
        XCTAssertEqual(Set(sample.map { $0 % 80 }).count, 80, "every column")
        XCTAssertEqual(Set(sample.map { $0 / 80 }).count, 45, "every row")
    }

    func testReturnsWhenTheSampleGetsCalm() {
        var rule = inFullMotion()
        let sample = rule.tilesToCompare(of: all).count
        rule.compared(sample, of: 3600, changed: sample)
        XCTAssertEqual(rule.tilesToCompare(of: all).count, sample)
        rule.compared(sample, of: 3600, changed: sample * 8 / 10)
        XCTAssertEqual(rule.tilesToCompare(of: all), all)
    }

    func testFewCandidatesAreAlwaysCompared() {
        var rule = inFullMotion()
        XCTAssertEqual(rule.tilesToCompare(of: [3, 4, 5]), [3, 4, 5])
        rule.compared(3, of: 3, changed: 3)
        XCTAssertEqual(rule.tilesToCompare(of: all), all)
    }
}
