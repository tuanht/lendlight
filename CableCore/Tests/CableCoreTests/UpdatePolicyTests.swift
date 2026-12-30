import CableCore
import XCTest

final class UpdatePolicyTests: XCTestCase {
    private let day = 86_400.0, start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Quiet, with an update that is ready since `uptime` 0.
    private func waiting() -> UpdatePolicy {
        var policy = UpdatePolicy(canReplace: true)
        policy.setBusy(false, uptime: 0)
        policy.ready("0.11.0", uptime: 0, date: start)
        return policy
    }

    // MARK: The quiet moment

    func testInstallsOnceAfterAMinuteOfQuiet() {
        var policy = waiting()
        XCTAssertFalse(policy.shouldInstall(uptime: 59))
        XCTAssertTrue(policy.shouldInstall(uptime: 60))
        XCTAssertFalse(policy.shouldInstall(uptime: 61))
        XCTAssertFalse(policy.shouldInstall(uptime: 500))
        policy.setBusy(true, uptime: 510)
        policy.setBusy(false, uptime: 520)
        XCTAssertFalse(policy.shouldInstall(uptime: 579))
        XCTAssertTrue(policy.shouldInstall(uptime: 580))
    }

    func testThePictureStartsTheMinuteAgain() {
        var policy = waiting()
        policy.setBusy(true, uptime: 59)
        XCTAssertFalse(policy.shouldInstall(uptime: 60))
        XCTAssertFalse(policy.shouldInstall(uptime: 500))
        policy.setBusy(false, uptime: 500)
        XCTAssertFalse(policy.shouldInstall(uptime: 559))
        XCTAssertTrue(policy.shouldInstall(uptime: 560))
    }

    /// The apps report the same answer once a second.
    func testStayingQuietDoesNotStartTheMinuteAgain() {
        var policy = waiting()
        for second in 1 ... 60 { policy.setBusy(false, uptime: Double(second)) }
        XCTAssertTrue(policy.shouldInstall(uptime: 60))
    }

    func testWakingStartsTheMinuteAgain() {
        var policy = waiting()
        policy.woke(uptime: 59)
        XCTAssertFalse(policy.shouldInstall(uptime: 118))
        XCTAssertTrue(policy.shouldInstall(uptime: 119))
        policy.setBusy(true, uptime: 200)
        policy.woke(uptime: 210)
        XCTAssertFalse(policy.shouldInstall(uptime: 500), "waking doesn't end what keeps it busy")
    }

    func testTheMinuteBeginsWithTheUpdate() {
        var policy = UpdatePolicy(canReplace: true)
        policy.setBusy(false, uptime: 0)
        policy.ready("0.11.0", uptime: 100, date: start)
        XCTAssertFalse(policy.shouldInstall(uptime: 159))
        XCTAssertTrue(policy.shouldInstall(uptime: 160))
    }

    func testNothingToInstall() {
        var idle = UpdatePolicy(canReplace: true)
        idle.setBusy(false, uptime: 0)
        XCTAssertFalse(idle.shouldInstall(uptime: 100))

        var unknown = UpdatePolicy(canReplace: true)
        unknown.ready("0.11.0", uptime: 0, date: start)
        XCTAssertFalse(unknown.shouldInstall(uptime: 100), "the app hasn't said yet that it is quiet")

        var failed = waiting()
        failed.failed()
        XCTAssertFalse(failed.shouldInstall(uptime: 100))
        XCTAssertEqual(failed.state, .failed)
    }

    /// The user can still click Update Now when quitting was cancelled.
    func testKeepsWaitingUntilTheAppEnds() {
        var policy = waiting()
        XCTAssertTrue(policy.shouldInstall(uptime: 60))
        XCTAssertEqual(policy.state, .waiting("0.11.0"))
    }

    // MARK: What the user reads

    func testMenuAfterSevenDays() {
        var policy = waiting()
        XCTAssertNil(policy.menuTitle(date: start.addingTimeInterval(7 * day - 3600)))
        XCTAssertEqual(policy.menuTitle(date: start.addingTimeInterval(7 * day)), "Update to 0.11.0")
        policy.ready("0.11.0", uptime: 9, date: start.addingTimeInterval(6 * day))
        XCTAssertEqual(policy.menuTitle(date: start.addingTimeInterval(7 * day)), "Update to 0.11.0", "it still waits since the start")
        policy.failed()
        XCTAssertNil(policy.menuTitle(date: start.addingTimeInterval(8 * day)))
        XCTAssertNil(UpdatePolicy(canReplace: true).menuTitle(date: start))
    }

    func testLine() {
        var policy = UpdatePolicy(canReplace: true)
        XCTAssertEqual(policy.line(version: "0.10.0"), "Version 0.10.0")
        policy.ready("0.11.0", uptime: 0, date: start)
        XCTAssertEqual(policy.line(version: "0.10.0"), "Version 0.11.0 is ready")
        policy.failed()
        XCTAssertEqual(policy.line(version: "0.10.0"), "The update couldn't be installed.")
        XCTAssertEqual(UpdatePolicy(canReplace: false).line(version: "0.10.0"),
                       "This copy can't update itself. Download the new version.")
    }

    func testCopyThatCannotBeReplaced() {
        var policy = UpdatePolicy(canReplace: false)
        policy.setBusy(false, uptime: 0)
        policy.ready("0.11.0", uptime: 0, date: start)
        XCTAssertEqual(policy.state, .cannotReplace)
        XCTAssertFalse(policy.shouldInstall(uptime: 100))
        XCTAssertNil(policy.menuTitle(date: start.addingTimeInterval(8 * day)))
    }
}
