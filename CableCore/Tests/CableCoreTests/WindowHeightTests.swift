import CableCore
import XCTest

final class WindowHeightTests: XCTestCase {
    func testWholeHeightsStay() {
        XCTAssertEqual(WindowHeight.fitting(273, atMost: 917), 273)
    }

    /// Up, so that the content never has to scroll for part of a point.
    func testFractionsGoUp() {
        XCTAssertEqual(WindowHeight.fitting(274.5, atMost: 917), 275)
        XCTAssertEqual(WindowHeight.fitting(313.72, atMost: 917), 314)
    }

    func testNeverHigherThanTheScreen() {
        XCTAssertEqual(WindowHeight.fitting(1200, atMost: 917), 917)
        XCTAssertEqual(WindowHeight.fitting(916.8, atMost: 916.9), 916)
        XCTAssertEqual(WindowHeight.fitting(1200, atMost: 917.5), 917)
    }

    func testWithoutAScreen() {
        XCTAssertEqual(WindowHeight.fitting(274.5, atMost: .infinity), 275)
    }
}
