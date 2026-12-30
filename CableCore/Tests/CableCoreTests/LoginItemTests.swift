import CableCore
import ServiceManagement
import XCTest

@MainActor
final class LoginItemTests: XCTestCase {
    private final class FakeService: LoginService {
        var status = SMAppService.Status.notRegistered
        var fails = false
        private(set) var registrations = 0
        /// How many tries macOS refuses, as right after `unregister`.
        var refusals = 0

        func register() throws {
            if refusals > 0 {
                refusals -= 1
                throw CocoaError(.featureUnsupported)
            }
            if fails { throw CocoaError(.featureUnsupported) }
            registrations += 1
            status = .enabled
        }

        func unregister() throws {
            if fails { throw CocoaError(.featureUnsupported) }
            status = .notRegistered
        }
    }

    private let service = FakeService()
    /// One for each test, because `swift test --parallel` runs them at the same time in processes of their own.
    private lazy var suite = "LoginItemTests." + (invocation.map { NSStringFromSelector($0.selector) } ?? "")
    private lazy var settings = UserDefaults(suiteName: suite)!
    private lazy var item = LoginItem(service, settings: settings)

    override func setUp() async throws { settings.removePersistentDomain(forName: suite) }
    override func tearDown() async throws { settings.removePersistentDomain(forName: suite) }

    func testTurnsOnOnceAndStaysOffAfterwards() {
        item.turnOnOnce()
        XCTAssertTrue(item.isOn)
        item.set(false)
        item.turnOnOnce()
        XCTAssertFalse(item.isOn)
        // As after a restart of the app.
        LoginItem(service, settings: settings).turnOnOnce()
        XCTAssertFalse(item.isOn)
        XCTAssertEqual(service.registrations, 1)
    }

    func testAFailureDoesNotCount() {
        service.fails = true
        item.turnOnOnce()
        XCTAssertFalse(item.isOn)
        service.fails = false
        item.turnOnOnce()
        XCTAssertTrue(item.isOn)
    }

    /// The iMac's app ends itself only after a success.
    func testTellsWhetherItWorked() {
        XCTAssertTrue(item.set(true))
        service.fails = true
        XCTAssertFalse(item.set(false))
        XCTAssertTrue(item.isOn)
        service.fails = false
        XCTAssertTrue(item.set(false))
    }

    func testTheUsersOwnChoiceCounts() {
        item.set(true)
        item.set(false)
        item.turnOnOnce()
        XCTAssertFalse(item.isOn)
    }

    func testIsOnWhileMacOSWaitsForApproval() {
        service.status = .requiresApproval
        XCTAssertTrue(item.isOn)
        XCTAssertTrue(item.needsApproval)
    }

    // MARK: After an update

    private func item(build: String) -> LoginItem { LoginItem(service, settings: settings, build: build) }

    /// launchd remembers the exact build, and refuses to start another one.
    func testRegistersANewBuildAgain() async {
        item(build: "1").set(true)
        XCTAssertFalse(item(build: "1").needsRenewal)
        let updated = item(build: "2")
        XCTAssertTrue(updated.needsRenewal)
        await updated.renew {}
        XCTAssertTrue(updated.isOn)
        XCTAssertEqual(service.registrations, 2)
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    /// Version 0.9.0 saved no build.
    func testRegistersAgainAfterAnOldVersion() {
        item.set(true)
        XCTAssertTrue(item(build: "2").needsRenewal)
        XCTAssertFalse(item.needsRenewal, "Lendlight on the Mac isn't started by launchd")
    }

    func testRenewsNothingThatIsOff() {
        XCTAssertFalse(item(build: "2").needsRenewal)
        service.status = .requiresApproval
        XCTAssertFalse(item(build: "2").needsRenewal, "the user has turned it off in System Settings")
    }

    /// launchd has just started this build, so it knows it.
    func testAStartByLaunchdNeedsNoRenewal() {
        item(build: "1").set(true)
        item(build: "2").wasStartedByLaunchd()
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    func testTriesAgainWhileMacOSRefuses() async {
        item(build: "1").set(true)
        service.refusals = 3
        await item(build: "2").renew {}
        XCTAssertEqual(service.status, .enabled)
    }

    /// Also when the app ends in between.
    func testAFailedRenewalIsMadeUpForAtTheNextStart() async {
        item(build: "1").set(true)
        service.refusals = 1000
        await item(build: "2").renew {}
        XCTAssertEqual(service.status, .notRegistered)
        XCTAssertTrue(item(build: "2").isOn, "the user hasn't turned it off")
        XCTAssertTrue(item(build: "2").needsRenewal)
        service.refusals = 0
        await item(build: "2").renew {}
        XCTAssertEqual(service.status, .enabled)
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    func testTurningItOffMeanwhileWins() async {
        item(build: "1").set(true)
        let updated = item(build: "2")
        await updated.renew { updated.set(false) }
        XCTAssertFalse(updated.isOn)
        XCTAssertEqual(service.status, .notRegistered)
        XCTAssertFalse(updated.needsRenewal)
    }
}
