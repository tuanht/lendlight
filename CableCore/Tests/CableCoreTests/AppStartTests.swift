import XCTest
@testable import CableCore

final class AppStartTests: XCTestCase {
    /// One for each test, because `swift test --parallel` runs them at the same time in processes of their own.
    private lazy var suite = "AppStartTests." + (invocation.map { NSStringFromSelector($0.selector) } ?? "")
    private lazy var settings = UserDefaults(suiteName: suite)!

    override func setUp() { settings.removePersistentDomain(forName: suite) }
    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func start(at time: TimeInterval = 0, atLogin: Bool = false, takingOver windowWasOpen: Bool? = nil) -> AppStart {
        AppStart(isAtLogin: atLogin, windowBeforeHandOver: windowWasOpen, settings: settings, date: Date(timeIntervalSince1970: time))
    }

    func testOnlyTheUserOpensTheWindow() {
        XCTAssertTrue(start().opensWindow)
        XCTAssertFalse(start(atLogin: true).opensWindow)
    }

    /// Another copy takes over when "Open at login" is turned off on the iMac.
    func testAHandOverKeepsTheWindowAsItWas() {
        XCTAssertTrue(start(takingOver: true).opensWindow)
        XCTAssertFalse(start(takingOver: false).opensWindow)
    }

    func testAnUpdateKeepsTheWindowAsItWas() {
        for wasOpen in [true, false] {
            AppStart.updateRestarts(windowIsOpen: wasOpen, settings: settings, date: Date(timeIntervalSince1970: 0))
            XCTAssertEqual(start(at: 20).opensWindow, wasOpen)
            XCTAssertTrue(start(at: 30).opensWindow, "the note counts once")
        }
    }

    /// If the update fails after the app quit, the next start is the user's.
    func testAnOldNoteDoesNotCount() {
        AppStart.updateRestarts(windowIsOpen: false, settings: settings, date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(start(at: 121).opensWindow)
    }
}
