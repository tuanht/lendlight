import CableCore
import XCTest

final class IndicatorSegmentsTests: XCTestCase {
    func testSegments() {
        XCTAssertEqual(IndicatorSegments.fill(0.5625), Array(repeating: 1, count: 9) + Array(repeating: 0, count: 7))
        XCTAssertEqual(IndicatorSegments.fill(0.5625 + 1.0 / 64)[9], 0.25)
        XCTAssertEqual(IndicatorSegments.fill(1), Array(repeating: 1, count: 16))
        XCTAssertEqual(IndicatorSegments.fill(0), Array(repeating: 0, count: 16))
    }

    func testAlwaysSixteenFromZeroToOne() {
        for level in [-1, 0.01, 0.4999, 0.99, 7, .nan] {
            let fill = IndicatorSegments.fill(level)
            XCTAssertEqual(fill.count, 16)
            XCTAssertTrue(fill.allSatisfy { (0 ... 1).contains($0) }, "\(level)")
        }
    }
}
