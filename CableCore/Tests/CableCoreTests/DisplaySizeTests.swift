import XCTest
import CableCore

final class DisplaySizeTests: XCTestCase {
    func testTheFiveSizesFromSmallestToLargest() {
        XCTAssertEqual(DisplaySizes.all, [
            DisplaySize(width: 1600, height: 900),
            DisplaySize(width: 2048, height: 1152),
            DisplaySize(width: 2560, height: 1440),
            DisplaySize(width: 2880, height: 1620),
            DisplaySize(width: 3200, height: 1800),
        ])
    }

    func testStandardAndSmallerLargest() {
        XCTAssertEqual(DisplaySizes.standard, DisplaySize(width: 2560, height: 1440))
        XCTAssertEqual(DisplaySizes.smallerLargest, DisplaySize(width: 3008, height: 1692))
    }

    func testPixelsAreTwiceThePoints() {
        XCTAssertEqual(DisplaySizes.standard.pixelWidth, 5120)
        XCTAssertEqual(DisplaySizes.standard.pixelHeight, 2880)
        for size in DisplaySizes.all + [DisplaySizes.smallerLargest] {
            XCTAssertEqual(size.pixelWidth, 2 * size.width)
            XCTAssertEqual(size.pixelHeight, 2 * size.height)
        }
    }
}
