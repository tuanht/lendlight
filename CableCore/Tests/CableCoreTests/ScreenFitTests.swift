import CableCore
import XCTest

final class ScreenFitTests: XCTestCase {
    private func retina(_ width: Int, _ height: Int) -> ShownSize {
        ShownSize(points: PixelSize(width: width, height: height), pixels: PixelSize(width: 2 * width, height: 2 * height))
    }

    private lazy var normal = retina(2560, 1440)
    private lazy var smaller = retina(2048, 1152)
    private lazy var plain = ShownSize(points: smaller.pixels, pixels: smaller.pixels)
    private lazy var modes = [plain, normal, smaller, retina(1600, 900)]

    func testTakesTheRetinaSizeOfThePictureAndPutsItBack() {
        var fit = ScreenFit()
        XCTAssertEqual(fit.show(smaller.pixels, now: normal, offered: modes), smaller)
        XCTAssertEqual(fit.show(smaller.pixels, now: smaller, offered: modes), nil, "it fits already")
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal)
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), nil)
    }

    /// The size from before the first picture is the one to put back.
    func testAnotherPictureKeepsTheFirstSize() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        XCTAssertEqual(fit.show(PixelSize(width: 3200, height: 1800), now: smaller, offered: modes), retina(1600, 900))
        XCTAssertEqual(fit.show(PixelSize(width: 1600, height: 1200), now: retina(1600, 900), offered: modes), normal,
                       "the iMac has no such size, so the app scales")
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), nil)
    }

    func testBackAtTheFirstSizeNothingIsLeftToRestore() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        XCTAssertEqual(fit.show(normal.pixels, now: smaller, offered: modes), normal)
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), nil)
    }

    func testASizeThatSuitsIsLeftAlone() {
        var fit = ScreenFit()
        XCTAssertEqual(fit.show(normal.pixels, now: normal, offered: modes), nil)
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), nil)
    }

    /// In System Settings on the iMac, while the picture shows.
    func testASizePickedMeanwhileStays() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        XCTAssertEqual(fit.show(nil, now: retina(1600, 900), offered: modes), nil)
    }

    func testAfterAFailureNothingIsRestored() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        fit.failed()
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), nil)
    }

    func testAFailedSecondChangeStillPutsTheFirstSizeBack() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        _ = fit.show(PixelSize(width: 3200, height: 1800), now: smaller, offered: modes)
        fit.failed()
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal)
        fit.failed()
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal, "once more")
    }

    /// macOS can still name the old size right after a change.
    func testAnOldReportDoesNotKeepTheChangedSize() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        XCTAssertEqual(fit.present(normal), smaller)
        XCTAssertEqual(fit.show(nil, now: normal, offered: modes), normal)

        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        _ = fit.show(PixelSize(width: 3200, height: 1800), now: smaller, offered: modes)
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal)
    }

    func testARestoreIsDueUntilItWorks() {
        var fit = ScreenFit()
        XCTAssertNil(fit.show(nil, now: normal, offered: modes))
        XCTAssertFalse(fit.isRestoreDue)
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        XCTAssertFalse(fit.isRestoreDue, "the picture shows")
        XCTAssertNil(fit.show(nil, now: nil, offered: []), "macOS names no screen")
        XCTAssertTrue(fit.isRestoreDue)
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal)
        fit.failed()
        XCTAssertTrue(fit.isRestoreDue)
        XCTAssertEqual(fit.show(nil, now: smaller, offered: modes), normal)
        XCTAssertFalse(fit.isRestoreDue)
    }

    func testANewPictureEndsTheRestore() {
        var fit = ScreenFit()
        _ = fit.show(smaller.pixels, now: normal, offered: modes)
        _ = fit.show(nil, now: nil, offered: [])
        XCTAssertNil(fit.show(smaller.pixels, now: smaller, offered: modes))
        XCTAssertFalse(fit.isRestoreDue)
    }
}
