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

    /// `SleepCheck` notices most missing reports. Without a real display it can't.
    func testADisplayThatSleepsWithoutAReportIsTriedForTenSeconds() {
        var patience = PicturePatience()
        for time in stride(from: 100.0, to: 110, by: 1) {
            XCTAssertEqual(patience.failed(at: time, displaySleeps: true, hasWaited: false), .tryAgain(after: 1))
        }
        XCTAssertEqual(patience.failed(at: 110, displaySleeps: true, hasWaited: false), .giveUp)
        XCTAssertEqual(patience.failed(at: 111, displaySleeps: true, hasWaited: false), .tryAgain(after: 1), "after a click")
    }

    func testAFailureLongAfterAnotherStartsAgain() {
        var patience = PicturePatience()
        _ = patience.failed(at: 100, displaySleeps: true, hasWaited: false)
        XCTAssertEqual(patience.failed(at: 500, displaySleeps: true, hasWaited: false), .tryAgain(after: 1))
    }

    /// After a new size or another screen, macOS may not list the display for a while.
    func testTriesAgainForTenSecondsAfterADisplayChange() {
        var patience = PicturePatience()
        patience.displayChanged(at: 100)
        XCTAssertEqual(patience.failed(at: 100.5, displaySleeps: false, hasWaited: false), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 109.9, displaySleeps: false, hasWaited: true), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 110, displaySleeps: false, hasWaited: false), .lookAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 111, displaySleeps: false, hasWaited: true), .giveUp)
    }

    /// The capture can fail before anybody knows of the change.
    func testAChangeDuringTheSecondLookCounts() {
        var patience = PicturePatience()
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: false), .lookAgain(after: 1))
        patience.displayChanged(at: 100.2)
        XCTAssertEqual(patience.failed(at: 101, displaySleeps: false, hasWaited: true), .tryAgain(after: 1))
    }

    /// Each try can itself create the display anew.
    func testGivesUpAlthoughTheDisplayKeepsChanging() {
        var patience = PicturePatience(), time = 100.0
        patience.displayChanged(at: time)
        while patience.failed(at: time, displaySleeps: false, hasWaited: true) != .giveUp, time < 1000 {
            time += 3
            patience.displayChanged(at: time)
        }
        XCTAssertEqual(time, 130)
    }

    func testAsleepAChangeStartsNothing() {
        var patience = PicturePatience()
        patience.displayChanged(at: 100)
        patience.slept()
        XCTAssertEqual(patience.failed(at: 101, displaySleeps: false, hasWaited: false), .waitForWaking)
    }
}
