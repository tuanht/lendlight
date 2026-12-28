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

    func testAFailureAfterAnotherStartStandsAlone() {
        var patience = PicturePatience()
        _ = patience.failed(at: 100, displaySleeps: true, hasWaited: false)
        patience.started()
        XCTAssertEqual(patience.failed(at: 500, displaySleeps: true, hasWaited: false), .tryAgain(after: 1))
    }

    // MARK: A picture between the failures

    /// The user tries all sizes, and each change fails once before the picture is back.
    func testFailuresThatRecoveredDoNotAddUp() {
        var patience = PicturePatience()
        for time in stride(from: 100.0, to: 300, by: 4) {
            patience.displayChanged(at: time)
            XCTAssertEqual(patience.failed(at: time + 1.5, displaySleeps: false, hasWaited: false), .tryAgain(after: 1), "at \(time)")
            patience.showed(at: time + 3)
        }
    }

    /// A still screen brings no second frame, so the time since the first one counts.
    func testAPictureThatEndsAtOnceIsNoRecovery() {
        var patience = PicturePatience(), time = 100.0
        patience.displayChanged(at: time)
        while patience.failed(at: time, displaySleeps: false, hasWaited: true) != .giveUp, time < 1000 {
            patience.showed(at: time + 1.5)
            time += 3
            patience.displayChanged(at: time)
        }
        XCTAssertEqual(time, 130)
    }

    /// Slow tries, such as creating the display and then waiting for its size.
    func testGivesUpAlthoughEachTryTakesLong() {
        var patience = PicturePatience(), time = 100.0
        patience.displayChanged(at: time)
        while patience.failed(at: time, displaySleeps: false, hasWaited: true) != .giveUp, time < 1000 {
            time += 22
            patience.displayChanged(at: time)
        }
        XCTAssertEqual(time, 144)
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

    /// The display can be an old one by then, as after a cable that was out for a moment.
    func testASilentCaptureGetsOneMoreTry() {
        var patience = PicturePatience()
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: false, isSilent: true), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 109, displaySleeps: false, hasWaited: false, isSilent: true), .lookAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 110, displaySleeps: false, hasWaited: true), .giveUp)
        // The user clicked.
        patience.started()
        XCTAssertEqual(patience.failed(at: 200, displaySleeps: false, hasWaited: false, isSilent: true), .tryAgain(after: 1))
    }

    /// The try after a change is the one more.
    func testASilentCaptureOfANewDisplayGetsNoThirdTry() {
        var patience = PicturePatience()
        patience.displayChanged(at: 100)
        XCTAssertEqual(patience.failed(at: 108, displaySleeps: false, hasWaited: false, isSilent: true), .tryAgain(after: 1))
        XCTAssertEqual(patience.failed(at: 117, displaySleeps: false, hasWaited: false, isSilent: true), .lookAgain(after: 1))
    }

    func testAPictureInBetweenAllowsASilentCaptureAnotherTry() {
        var patience = PicturePatience()
        XCTAssertEqual(patience.failed(at: 100, displaySleeps: false, hasWaited: false, isSilent: true), .tryAgain(after: 1))
        patience.showed(at: 102)
        XCTAssertEqual(patience.failed(at: 200, displaySleeps: false, hasWaited: false, isSilent: true), .tryAgain(after: 1))
    }
}
