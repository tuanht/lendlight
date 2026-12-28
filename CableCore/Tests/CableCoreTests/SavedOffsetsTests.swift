import CableCore
import XCTest

final class SavedOffsetsTests: XCTestCase {
    private let one = Data([1, 2, 3]), other = Data([4])

    func testEachSenderHasItsOwn() {
        var offsets = SavedOffsets(stored: nil)
        XCTAssertEqual(offsets[one], 0)
        offsets[one] = -0.25
        XCTAssertEqual(SavedOffsets(stored: offsets.stored)[one], -0.25)
        XCTAssertEqual(offsets[other], 0)
        offsets[one] = 0
        XCTAssertTrue(offsets.stored.isEmpty)
    }

    func testUnreadableOnesAreLeftOut() {
        XCTAssertTrue(SavedOffsets(stored: "text").stored.isEmpty)
        let key = one.base64EncodedString()
        for bad in [Double.nan, .infinity, 1.5, -1.5] {
            XCTAssertEqual(SavedOffsets(stored: [key: bad])[one], 0)
        }
        XCTAssertEqual(SavedOffsets(stored: [key: "text", "x": 0.5]).stored, ["x": 0.5])
    }
}
