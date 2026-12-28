import CableCore
import XCTest

final class CaptureOrderTests: XCTestCase {
    private let large = PixelSize(width: 5120, height: 2880), small = PixelSize(width: 4096, height: 2304)

    /// Captures in `large`, after a first frame.
    private func started() -> CaptureOrder {
        var order = CaptureOrder()
        XCTAssertTrue(order.isWaiting)
        XCTAssertEqual(order.frame(large, .bgr24), .everything)
        XCTAssertFalse(order.isWaiting)
        return order
    }

    func testOnlyTheFirstFrameCountsAsChangedEverywhere() {
        var order = started()
        XCTAssertEqual(order.frame(large, .bgr24), .listed)
        XCTAssertEqual(order.frame(large, .nv12), .everything, "and the first in another format")
        XCTAssertEqual(order.frame(large, .nv12), .listed)
    }

    func testFramesOfTheOldSizeAreDropped() {
        var order = started()
        order.change(to: small)
        XCTAssertEqual(order.frame(large, .bgr24), .drop)
        order.changed()
        XCTAssertEqual(order.frame(large, .bgr24), .drop, "some can still come")
        XCTAssertTrue(order.isWaiting)
        XCTAssertEqual(order.frame(small, .bgr24), .everything)
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(order.frame(small, .bgr24), .listed)
    }

    /// On a still screen, no second one would come.
    func testANewSizeCountsBeforeMacOSAnswers() {
        var order = started()
        order.change(to: small)
        XCTAssertEqual(order.frame(small, .bgr24), .everything)
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(order.frame(small, .bgr24), .everything, "the list is not trusted yet")
        order.changed()
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(order.frame(small, .bgr24), .listed)
    }

    /// 2560 x 1440 and 3200 x 1800 are sent in the same size.
    func testWithTheSameSizeAFrameFromAfterTheChangeIsNeeded() {
        var order = started()
        order.change(to: large)
        XCTAssertEqual(order.frame(large, .bgr24), .everything, "it may be from before")
        XCTAssertTrue(order.isWaiting)
        order.changed()
        XCTAssertTrue(order.isWaiting)
        XCTAssertEqual(order.frame(large, .bgr24), .everything)
        XCTAssertFalse(order.isWaiting, "a still screen may bring no other")
        XCTAssertEqual(order.frame(large, .bgr24), .everything, "the one before can still have been an old one")
        XCTAssertEqual(order.frame(large, .bgr24), .listed)
    }

    /// The capture started again, and before its first frame the user picked another size that is sent alike.
    func testAChangeBeforeTheFirstFrameTrustsNoOldFrame() {
        var order = CaptureOrder()
        order.change(to: large)
        XCTAssertEqual(order.frame(large, .bgr24), .everything)
        XCTAssertTrue(order.isWaiting, "it may be from before")
        order.changed()
        XCTAssertEqual(order.frame(large, .bgr24), .everything)
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(order.frame(large, .bgr24), .everything)
        XCTAssertEqual(order.frame(large, .bgr24), .listed)
    }

    /// Otherwise a size that macOS rounds would leave the iMac without a picture.
    func testAfterARestartEverySizeCounts() {
        var order = CaptureOrder()
        XCTAssertEqual(order.frame(PixelSize(width: 1366, height: 768), .bgr24), .everything)
    }
}
