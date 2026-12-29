import CableCore
import ServiceManagement
import XCTest

@MainActor
final class LoginItemTests: XCTestCase {
    private final class FakeService: LoginService {
        var status = SMAppService.Status.notRegistered
        var fails = false
        private(set) var registrations = 0

        func register() throws {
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
}
