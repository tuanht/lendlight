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
        /// What launchd does at once.
        var startCopy: (() -> Void)?

        func register() throws {
            if refusals > 0 {
                refusals -= 1
                throw CocoaError(.featureUnsupported)
            }
            if fails { throw CocoaError(.featureUnsupported) }
            registrations += 1
            status = .enabled
            startCopy?()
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

    /// launchd starts a copy with each registration, except the first `refused` times.
    private func launchd(starts build: String, afterRefusing refused: Int = 0) {
        let first = service.registrations + refused
        service.startCopy = { [service, settings] in
            if service.registrations > first { LoginItem.wasStartedByLaunchd(build: build, settings: settings) }
        }
    }

    private func turnOn(build: String) {
        launchd(starts: build)
        item(build: build).set(true)
    }

    /// launchd remembers the exact build, and refuses to start another one.
    func testRegistersANewBuildAgain() async {
        turnOn(build: "1")
        XCTAssertFalse(item(build: "1").needsRenewal)
        let updated = item(build: "2")
        XCTAssertTrue(updated.needsRenewal)
        launchd(starts: "2")
        await updated.renew {}
        XCTAssertTrue(updated.isOn)
        XCTAssertEqual(service.registrations, 2)
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    /// Right after an update, macOS registers it without a word, but launchd still expects the old build.
    func testRegistersUntilLaunchdStartsIt() async {
        turnOn(build: "1")
        launchd(starts: "2", afterRefusing: 3)
        await item(build: "2").renew {}
        XCTAssertEqual(service.registrations, 5)
        XCTAssertEqual(service.status, .enabled)
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    /// Measured on the iMac: launchd tries again after 10 seconds, and notices the new build only then. The next registration
    /// works. Taking one back every 5 seconds never did.
    func testLeavesARegistrationAloneUntilLaunchdHasTriedAgain() async {
        turnOn(build: "1")
        var pauses = 0, registeredAt = 0, hasNoticed = false
        service.startCopy = { [settings] in
            registeredAt = pauses
            if hasNoticed { LoginItem.wasStartedByLaunchd(build: "2", settings: settings) }
        }
        await item(build: "2").renew {
            pauses += 1
            if self.service.status == .enabled, pauses - registeredAt >= 5 { hasNoticed = true }
        }
        XCTAssertFalse(item(build: "2").needsRenewal)
        XCTAssertEqual(service.registrations, 3)
        XCTAssertLessThanOrEqual(pauses, 8, "about 40 seconds")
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

    func testTriesAgainWhileMacOSRefuses() async {
        turnOn(build: "1")
        launchd(starts: "2")
        service.refusals = 3
        await item(build: "2").renew {}
        XCTAssertEqual(service.status, .enabled)
        XCTAssertFalse(item(build: "2").needsRenewal)
    }

    /// Also when the app ends in between.
    func testAFailedRenewalIsMadeUpForAtTheNextStart() async {
        turnOn(build: "1")
        launchd(starts: "2")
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
        turnOn(build: "1")
        let updated = item(build: "2")
        await updated.renew { updated.set(false) }
        XCTAssertFalse(updated.isOn)
        XCTAssertEqual(service.status, .notRegistered)
        XCTAssertFalse(updated.needsRenewal)
    }

    /// The user has just turned it on, and launchd may still expect the build before an update.
    func testAFreshRegistrationIsNotTakenBackAtOnce() async {
        launchd(starts: "2")
        let fresh = item(build: "2")
        service.startCopy = nil
        fresh.set(true)
        XCTAssertTrue(fresh.needsRenewal, "launchd hasn't started it yet")
        await fresh.renew(isFresh: true) { LoginItem.wasStartedByLaunchd(build: "2", settings: self.settings) }
        XCTAssertEqual(service.registrations, 1)
        XCTAssertFalse(fresh.needsRenewal)
    }

    func testAFreshRegistrationThatLaunchdRefusesIsMadeAgain() async {
        launchd(starts: "2", afterRefusing: 1)
        let fresh = item(build: "2")
        fresh.set(true)
        await fresh.renew(isFresh: true) {}
        XCTAssertEqual(service.registrations, 2)
        XCTAssertFalse(fresh.needsRenewal)
    }

    /// Another renewal takes over when the user clicks again.
    func testACancelledRenewalStops() async {
        turnOn(build: "1")
        let updated = item(build: "2")
        let task = Task { await updated.renew { withUnsafeCurrentTask { $0?.cancel() } } }
        await task.value
        XCTAssertEqual(service.registrations, 1)
        XCTAssertTrue(updated.needsRenewal, "the next one goes on")
    }
}
