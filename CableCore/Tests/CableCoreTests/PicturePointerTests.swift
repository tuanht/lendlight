import CableCore
import XCTest

final class PicturePointerTests: XCTestCase {
    private var pointer = PicturePointer(isInFront: true, isActive: true)

    func testHiddenOverThePicture() {
        XCTAssertTrue(pointer.isHidden)
    }

    func testShowsWithTheBar() {
        pointer.showsBar = true
        XCTAssertFalse(pointer.isHidden)
        pointer.showsBar = false
        XCTAssertTrue(pointer.isHidden)
    }

    func testShowsForAQuestion() {
        pointer.isAsking = true
        XCTAssertFalse(pointer.isHidden)
    }

    func testShowsInAnotherSpaceAndAnotherApp() {
        pointer.isInFront = false
        XCTAssertFalse(pointer.isHidden)
        pointer.isInFront = true
        pointer.isActive = false
        XCTAssertFalse(pointer.isHidden)
    }

    func testShowsWithoutAPicture() {
        XCTAssertFalse(PicturePointer().isHidden)
    }
}
