import CableCore
import XCTest

final class SleepCheckTests: XCTestCase {
    /// Reported at 0.
    private func check(asleep: Bool) -> SleepCheck {
        var check = SleepCheck()
        check.reported(isAsleep: asleep, at: 0)
        return check
    }

    // MARK: Whom to ask

    func testARealDisplayDecides() {
        XCTAssertEqual(SleepCheck.Displays(real: [true], own: []), .real(areAsleep: true))
        XCTAssertEqual(SleepCheck.Displays(real: [true, true], own: [false]), .real(areAsleep: true))
        XCTAssertEqual(SleepCheck.Displays(real: [false], own: [true]), .real(areAsleep: false))
        XCTAssertEqual(SleepCheck.Displays(real: [true, false], own: []), .real(areAsleep: false), "one that is awake is enough")
        XCTAssertEqual(SleepCheck.Displays(real: [], own: [true]), .onlyOwn(isAsleep: true))
        XCTAssertEqual(SleepCheck.Displays(real: [], own: [false]), .onlyOwn(isAsleep: false))
        XCTAssertEqual(SleepCheck.Displays(real: [], own: []), .none)
    }

    // MARK: Without a real display

    /// macOS might say for ever that the virtual display sleeps.
    func testAVirtualDisplayNeverMeansAsleep() {
        var check = check(asleep: false)
        for time in 0 ..< 100 { XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: true), time: Double(time))) }
    }

    /// Or that it is awake. A report must not be undone by that, or the iMac would never sleep.
    func testAVirtualDisplayThatNeverSleepsMeansNothing() {
        var check = check(asleep: true)
        for time in 0 ..< 100 { XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: false), time: Double(time))) }
    }

    func testAVirtualDisplayThatWakesCounts() {
        var check = check(asleep: true)
        XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: true), time: 50))
        XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: false), time: 100))
        XCTAssertTrue(check.looked(at: .onlyOwn(isAsleep: false), time: 101))
        // It has to be seen asleep again after the next report.
        check.reported(isAsleep: false, at: 101)
        check.reported(isAsleep: true, at: 200)
        XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: false), time: 300))
        XCTAssertFalse(check.looked(at: .onlyOwn(isAsleep: false), time: 301))
    }

    // MARK: Missing reports

    func testAMissingReportIsNoticedOnTheSecondLook() {
        for asleep in [true, false] {
            var check = check(asleep: asleep)
            XCTAssertFalse(check.looked(at: .real(areAsleep: !asleep), time: 100))
            XCTAssertFalse(check.looked(at: .real(areAsleep: !asleep), time: 100.1), "too soon to be a second look")
            XCTAssertTrue(check.looked(at: .real(areAsleep: !asleep), time: 101))
        }
    }

    func testOneOddLookChangesNothing() {
        var check = check(asleep: false)
        for time in stride(from: 100.0, to: 120, by: 2) {
            XCTAssertFalse(check.looked(at: .real(areAsleep: true), time: time))
            XCTAssertFalse(check.looked(at: .real(areAsleep: false), time: time + 1))
        }
    }

    /// The report and the state of the displays need not change at the same moment.
    func testAFreshReportCounts() {
        for asleep in [true, false] {
            var check = check(asleep: asleep)
            for time in [0.5, 1.5, 2.5] { XCTAssertFalse(check.looked(at: .real(areAsleep: !asleep), time: time)) }
            XCTAssertTrue(check.looked(at: .real(areAsleep: !asleep), time: 3.5))
        }
    }

    func testAnUnknownStateChangesNothing() {
        for asleep in [true, false] {
            var check = check(asleep: asleep)
            for time in 0 ..< 100 { XCTAssertFalse(check.looked(at: .none, time: Double(time))) }
        }
    }

    // MARK: Other signs of waking

    func testSignsOfWaking() {
        XCTAssertTrue(check(asleep: true).isWokenByUnlocking)
        XCTAssertFalse(check(asleep: false).isWokenByUnlocking)
        XCTAssertTrue(check(asleep: true).isWokenWithTheMac(.real(areAsleep: false)))
        XCTAssertTrue(check(asleep: true).isWokenWithTheMac(.onlyOwn(isAsleep: true)), "nobody else could tell")
        XCTAssertFalse(check(asleep: true).isWokenWithTheMac(.real(areAsleep: true)))
        XCTAssertFalse(check(asleep: false).isWokenWithTheMac(.real(areAsleep: false)))
    }
}
