import CableCore
import XCTest

final class DisplaySizePolicyTests: XCTestCase {
    private static let moreSpace = DisplaySize(width: 3200, height: 1800)
    private static let largerText = DisplaySize(width: 1600, height: 900)

    private func retina(_ width: Int, _ height: Int) -> ShownSize {
        ShownSize(points: PixelSize(width: width, height: height), pixels: PixelSize(width: 2 * width, height: 2 * height))
    }

    private func plain(_ width: Int, _ height: Int) -> ShownSize {
        ShownSize(points: PixelSize(width: width, height: height), pixels: PixelSize(width: width, height: height))
    }

    /// Disturbed at 0, and the default size is captured since 0.4.
    private func settledAtDefault() -> DisplaySizePolicy {
        var p = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        _ = p.handle(.disturbed, at: 0)
        _ = p.handle(.shows(plain(5120, 2880)), at: 0.2)
        _ = p.handle(.shows(retina(2560, 1440)), at: 0.4)
        return p
    }

    /// The user picked More Space at 10.
    private func settledAtMoreSpace() -> DisplaySizePolicy {
        var p = settledAtDefault()
        _ = p.handle(.shows(retina(3200, 1800)), at: 10)
        return p
    }

    func testRetinaHasTwoPixelsPerPoint() {
        XCTAssertTrue(retina(2560, 1440).isRetina)
        XCTAssertFalse(plain(5120, 2880).isRetina)
    }

    // MARK: After a disturbance

    func testDefaultIsChosenWhenMacOSStartsIn1x() {
        var p = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        XCTAssertEqual(p.handle(.disturbed, at: 0), [])
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 0.2), [.select(DisplaySizes.standard)])
        XCTAssertEqual(p.handle(.shows(retina(2560, 1440)), at: 0.4), [.capture(retina(2560, 1440))])
    }

    func testTheWantedSizeIn1xIsNotTheWantedSize() {
        var p = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(plain(2560, 1440)), at: 0.2), [.select(DisplaySizes.standard)])
    }

    func testTheWantedSizeAtOnceIsCaptured() {
        var p = DisplaySizePolicy(saved: Self.moreSpace, offered: DisplaySizes.all)
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 0.2), [.capture(retina(3200, 1800))])
        XCTAssertEqual(p.handle(.disturbed, at: 20), [])
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 20.2), [], "it is captured already")
    }

    func testPickReturnsAfterWaking() {
        var p = settledAtMoreSpace()
        XCTAssertEqual(p.handle(.disturbed, at: 20), [])
        XCTAssertEqual(p.handle(.shows(retina(2560, 1440)), at: 21), [.select(Self.moreSpace)])
    }

    func testGivesInAfterFiveTries() {
        var p = DisplaySizePolicy(saved: Self.largerText, offered: DisplaySizes.all)
        _ = p.handle(.disturbed, at: 0)
        for time in [0.5, 1, 1.5, 2, 2.5] {
            XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: time), [.select(Self.largerText)])
        }
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 3), [.capture(plain(5120, 2880))])
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 9), [])
    }

    /// macOS chose the size it gives in to, so the user's own must return.
    func testGivingInSavesNothing() {
        var p = settledAtMoreSpace()
        _ = p.handle(.disturbed, at: 20)
        for _ in 1 ... 5 {
            XCTAssertEqual(p.handle(.shows(retina(2560, 1440)), at: 21), [.select(Self.moreSpace)])
        }
        XCTAssertEqual(p.handle(.shows(retina(2048, 1152)), at: 22), [.capture(retina(2048, 1152))])
        _ = p.handle(.disturbed, at: 30)
        XCTAssertEqual(p.handle(.shows(retina(2048, 1152)), at: 31), [.select(Self.moreSpace)])
    }

    /// The 5 seconds can be over before the 5 tries are. The size didn't change since, so it is nobody's pick.
    func testGivesInWhenTheTimeIsOver() {
        var p = settledAtMoreSpace()
        _ = p.handle(.disturbed, at: 20)
        XCTAssertEqual(p.handle(.shows(retina(2048, 1152)), at: 24), [.select(Self.moreSpace)])
        XCTAssertEqual(p.handle(.shows(retina(2048, 1152)), at: 26), [.capture(retina(2048, 1152))])
        XCTAssertEqual(p.handle(.shows(retina(2048, 1152)), at: 27), [])
    }

    func testADisturbanceDuringTheFiveSecondsStartsThemAgain() {
        var p = settledAtDefault()
        _ = p.handle(.disturbed, at: 20)
        _ = p.handle(.disturbed, at: 24)
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 28.9), [.select(DisplaySizes.standard)])
        XCTAssertEqual(p.handle(.shows(retina(2560, 1440)), at: 28.95), [])
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 29), [.capture(retina(3200, 1800)), .save(Self.moreSpace)])
    }

    func testTheTriesCountAnewAfterEachDisturbance() {
        var p = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        // The second one comes during the 5 seconds of the first.
        for start in [0.0, 2, 20] {
            _ = p.handle(.disturbed, at: start)
            for _ in 1 ... 5 {
                XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: start + 1), [.select(DisplaySizes.standard)])
            }
            XCTAssertFalse(p.handle(.shows(plain(5120, 2880)), at: start + 1).contains(.select(DisplaySizes.standard)))
        }
    }

    // MARK: Picks

    func testPickInSystemSettingsStaysAndIsSaved() {
        var p = settledAtDefault()
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 10),
                       [.capture(retina(3200, 1800)), .save(DisplaySize(width: 3200, height: 1800))])
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 11), [])
    }

    func testAPickCountsExactlyAfterFiveSeconds() {
        var early = settledAtDefault()
        XCTAssertEqual(early.handle(.shows(retina(3200, 1800)), at: 4.9), [.select(DisplaySizes.standard)])
        var late = settledAtDefault()
        XCTAssertEqual(late.handle(.shows(retina(3200, 1800)), at: 5), [.capture(retina(3200, 1800)), .save(Self.moreSpace)])
    }

    func testOtherSizesAreFollowedButNotSaved() {
        var p = settledAtMoreSpace()
        XCTAssertEqual(p.handle(.shows(retina(800, 600)), at: 40), [.capture(retina(800, 600))])
        _ = p.handle(.disturbed, at: 50)
        XCTAssertEqual(p.handle(.shows(retina(800, 600)), at: 51), [.select(Self.moreSpace)])
    }

    func testAnOfferedSizeIn1xIsNotSaved() {
        var p = settledAtDefault()
        XCTAssertEqual(p.handle(.shows(plain(3200, 1800)), at: 10), [.capture(plain(3200, 1800))])
    }

    /// It would only write what is saved already, or a size that stands in for the saved one.
    func testTheWantedSizeIsNotSavedAgain() {
        var p = settledAtMoreSpace()
        _ = p.handle(.shows(retina(800, 600)), at: 40)
        XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 41), [.capture(retina(3200, 1800))])
    }

    /// Nobody knows yet who chose it.
    func testAFirstReportIsNotSaved() {
        var early = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        XCTAssertEqual(early.handle(.shows(retina(3200, 1800)), at: 1), [.capture(retina(3200, 1800))])
        XCTAssertEqual(early.handle(.shows(retina(2048, 1152)), at: 2), [.capture(retina(2048, 1152))], "still before any disturbance")
        var late = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
        _ = late.handle(.disturbed, at: 0)
        XCTAssertEqual(late.handle(.shows(retina(3200, 1800)), at: 6), [.capture(retina(3200, 1800))])
    }

    // MARK: Sizes that this Mac doesn't offer

    func testAStandInIsNeverSaved() {
        let standIn = DisplaySizes.smallerLargest
        var p = DisplaySizePolicy(saved: Self.moreSpace, offered: DisplaySizes.all.dropLast() + [standIn])
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 4.9), [.select(standIn)])
        XCTAssertEqual(p.handle(.shows(retina(3008, 1692)), at: 5.1), [.capture(retina(3008, 1692))], "macOS took its time")
    }

    func testMissingSizeBecomesTheNearest() {
        let offered: [DisplaySize] = DisplaySizes.all.dropLast() + [DisplaySizes.smallerLargest]
        var p = DisplaySizePolicy(saved: Self.moreSpace, offered: offered)
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 0.2), [.select(DisplaySize(width: 3008, height: 1692))])
        XCTAssertEqual(p.handle(.shows(retina(3008, 1692)), at: 0.4), [.capture(retina(3008, 1692))], "the saved one stays saved")
    }

    func testTheNearestCanBeLarger() {
        var p = DisplaySizePolicy(saved: DisplaySize(width: 1920, height: 1080), offered: DisplaySizes.all)
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(retina(1600, 900)), at: 0.2), [.select(DisplaySize(width: 2048, height: 1152))])
    }

    func testAMissingDefaultBecomesTheNearest() {
        var p = DisplaySizePolicy(saved: nil, offered: [Self.largerText, DisplaySize(width: 2880, height: 1620)])
        _ = p.handle(.disturbed, at: 0)
        XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 0.2), [.select(DisplaySize(width: 2880, height: 1620))])
    }
}
