import CableCore
import XCTest

final class SavedSizesTests: XCTestCase {
    private let iMac = Data([1, 2, 3]), other = Data([4])
    private let moreSpace = DisplaySize(width: 3200, height: 1800)

    func testEachIMacHasItsOwnSize() {
        var sizes = SavedSizes(stored: nil)
        XCTAssertNil(sizes[iMac])
        sizes[iMac] = moreSpace
        sizes[other] = DisplaySizes.standard
        let read = SavedSizes(stored: sizes.stored)
        XCTAssertEqual(read[iMac], moreSpace)
        XCTAssertEqual(read[other], DisplaySizes.standard)
    }

    func testForgettingLeavesNothingBehind() {
        var sizes = SavedSizes(stored: nil)
        sizes[iMac] = moreSpace
        sizes[iMac] = nil
        XCTAssertTrue(sizes.stored.isEmpty)
    }

    /// Settings can be edited by hand.
    func testUnreadableEntriesCountAsMissing() {
        let key = iMac.base64EncodedString()
        for value in ["3200x1800", [3200], [3200, 0], [-1, 5], [1, 2, 3], ["a", "b"], 5] as [Any] {
            XCTAssertNil(SavedSizes(stored: [key: value])[iMac], "\(value)")
        }
        XCTAssertNil(SavedSizes(stored: "text")[iMac])
        XCTAssertEqual(SavedSizes(stored: [key: [3200, 1800], "x": 5])[iMac], moreSpace)
    }
}
