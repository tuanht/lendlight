import CableCore
import XCTest

final class PicturePatienceTests: XCTestCase {
    func testWaitsForWakingWhileTheDisplaySleeps() {
        var patience = PicturePatience()
        patience.slept()
        XCTAssertTrue(patience.isAsleep)
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: true, hasWaited: false), .waitForWaking)
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: true), .waitForWaking)
    }

    /// Displays come back one after the other, and macOS may refuse at first.
    func testTriesAgainForTenSecondsAfterWaking() {
        var patience = PicturePatience()
        patience.slept()
        patience.woke(at: 100)
        XCTAssertFalse(patience.isAsleep)
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: false), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 109.9, displaySleeps: false, hasWaited: false), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 110, displaySleeps: false, hasWaited: true), .giveUp)
    }

    /// The capture can end just before macOS says that the display sleeps.
    func testLooksASecondTimeBeforeGivingUp() {
        var patience = PicturePatience()
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: false), .lookAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 101, displaySleeps: false, hasWaited: true), .giveUp)
        patience.slept()
        XCTAssertEqual(patience.failed(at: 101, displaySleeps: false, hasWaited: true), .waitForWaking)
    }

    /// Without a report of the sleep, there may be none of the waking either.
    func testADisplayThatSleepsWithoutAReportIsTriedAgain() {
        let patience = PicturePatience()
        for hasWaited in [false, true] {
            XCTAssertEqual(patience.failed(at: 100, displaySleeps: true, hasWaited: hasWaited), .tryAgain(after: 1))
        }
    }
}
