import CableCore
import XCTest

final class MacScreenTests: XCTestCase {
    private typealias Event = MacScreen.Event

    private static let shown = Event.connection(isOpen: true, isPaused: false, picture: .on)
    private static let charger = Event.power(hasBattery: true, isOnCharger: true)
    private static let battery = Event.power(hasBattery: true, isOnCharger: false)
    private static let tenMinutes: TimeInterval = 600

    /// Connected, with the picture on, and on the charger.
    private func screen(after events: (Event, TimeInterval)...) -> MacScreen {
        var screen = MacScreen()
        screen.handle(Self.shown, at: 0)
        screen.handle(Self.charger, at: 0)
        for (event, time) in events { screen.handle(event, at: time) }
        return screen
    }

    // MARK: Keeping the lock screen visible

    func testLockedDisplayStaysOnForTenMinutes() {
        let screen = screen(after: (.locked(for: Self.tenMinutes), 100))
        XCTAssertEqual(screen.timeToStayAwake(at: 100), 600)
        XCTAssertEqual(screen.timeToStayAwake(at: 699), 1)
        XCTAssertNil(screen.timeToStayAwake(at: 700))
        XCTAssertNil(screen.timeToStayAwake(at: 5000))
    }

    func testOnlyWhileLocked() {
        XCTAssertNil(screen().timeToStayAwake(at: 0))
        let unlocked = screen(after: (.locked(for: Self.tenMinutes), 100), (.unlocked, 200))
        XCTAssertNil(unlocked.timeToStayAwake(at: 200))
        XCTAssertNil(unlocked.timeToStayAwake(at: 400))
    }

    func testLockingAgainStartsAgain() {
        let again = screen(after: (.locked(for: Self.tenMinutes), 100), (.unlocked, 200), (.locked(for: Self.tenMinutes), 300))
        XCTAssertEqual(again.timeToStayAwake(at: 700), 200)
        XCTAssertNil(again.timeToStayAwake(at: 900))
    }

    /// macOS may report the same lock twice.
    func testASecondReportDoesNotStartAgain() {
        let twice = screen(after: (.locked(for: Self.tenMinutes), 100), (.locked(for: Self.tenMinutes), 300))
        XCTAssertNil(twice.timeToStayAwake(at: 700))
    }

    func testUnpluggingTheChargerEndsItAtOnce() {
        var screen = screen(after: (.locked(for: Self.tenMinutes), 100), (Self.battery, 150))
        XCTAssertNil(screen.timeToStayAwake(at: 150))
        screen.handle(Self.charger, at: 200)
        XCTAssertEqual(screen.timeToStayAwake(at: 200), 500, "only the rest of the time")
        XCTAssertNil(self.screen(after: (Self.battery, 50), (.locked(for: Self.tenMinutes), 100)).timeToStayAwake(at: 100))
    }

    func testAMacWithoutABatteryIsAlwaysOnMains() {
        for isOnCharger in [true, false] {
            let mini = screen(after: (.power(hasBattery: false, isOnCharger: isOnCharger), 0), (.locked(for: Self.tenMinutes), 100))
            XCTAssertEqual(mini.timeToStayAwake(at: 100), 600)
        }
    }

    func testNothingIsHeldBeforeThePowerIsKnown() {
        var screen = MacScreen()
        screen.handle(Self.shown, at: 0)
        screen.handle(.locked(for: Self.tenMinutes), at: 0)
        XCTAssertNil(screen.timeToStayAwake(at: 0))
    }

    func testOnlyWhileTheIMacShowsThePicture() {
        for event in [Event.connection(isOpen: false, isPaused: false, picture: .on),
                      .connection(isOpen: true, isPaused: true, picture: .on),
                      .connection(isOpen: true, isPaused: false, picture: .notAllowed),
                      .connection(isOpen: true, isPaused: false, picture: .failed)] {
            var screen = screen(after: (.locked(for: Self.tenMinutes), 100), (event, 200))
            XCTAssertNil(screen.timeToStayAwake(at: 200), "\(event)")
            screen.handle(Self.shown, at: 300)
            XCTAssertEqual(screen.timeToStayAwake(at: 300), 400, "\(event)")
        }
    }

    /// Without unlocking, the display then follows macOS's own sleep time once the 10 minutes are over.
    func testWakingWithoutUnlockingDoesNotStartAgain() {
        var screen = screen(after: (.locked(for: Self.tenMinutes), 100), (.slept, 200))
        XCTAssertNil(screen.timeToStayAwake(at: 200))
        screen.handle(.woke, at: 300)
        XCTAssertEqual(screen.timeToStayAwake(at: 300), 400)
        screen.handle(.slept, at: 700)
        screen.handle(.woke, at: 800)
        XCTAssertNil(screen.timeToStayAwake(at: 800))
    }

    func testLockedDisplayMinutes() {
        let suite = "MacScreenTests", settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        settings.removePersistentDomain(forName: suite)
        XCTAssertEqual(MacScreen.lockedTime(in: settings), 600)
        // `defaults write` without a type saves text.
        for (value, seconds) in [(2, 120), ("2", 120), (0.5, 30), (0, 0), (-3, 0), ("x", 0), (1e300, 86400)] as [(Any, TimeInterval)] {
            settings.set(value, forKey: "lockedDisplayMinutes")
            XCTAssertEqual(MacScreen.lockedTime(in: settings), seconds, "\(value)")
        }
        settings.set(2, forKey: "lockedDisplayMinutes")
        let screen = screen(after: (.locked(for: MacScreen.lockedTime(in: settings)), 100))
        XCTAssertEqual(screen.timeToStayAwake(at: 219), 1)
        XCTAssertNil(screen.timeToStayAwake(at: 220))
    }

    // MARK: What the iMac is told

    func testStatusFollowsTheScreen() {
        var screen = screen()
        var seen = [screen.status]
        for event in [Event.locked(for: 600), .slept, .woke, .unlocked, .slept, .woke] {
            screen.handle(event, at: 1)
            seen.append(screen.status)
        }
        XCTAssertEqual(seen, [.active, .locked, .asleep, .locked, .active, .asleep, .active])
    }

    /// The iMac shows its own desktop then, so its screen must not follow the Mac to sleep.
    func testNoPictureComesFirst() {
        var screen = screen(after: (.connection(isOpen: true, isPaused: false, picture: .failed), 1), (.locked(for: 600), 2), (.slept, 3))
        XCTAssertEqual(screen.status, .noPicture)
        screen.handle(.connection(isOpen: true, isPaused: false, picture: .notAllowed), at: 4)
        XCTAssertEqual(screen.status, .noPicture)
        screen.handle(Self.shown, at: 5)
        XCTAssertEqual(screen.status, .asleep)
    }

    func testOnlySleepIsToldWhileTheUserDisconnectedTheDisplay() {
        for picture in [IMacLink.Picture.on, .failed, .notAllowed] {
            var screen = screen(after: (.connection(isOpen: true, isPaused: true, picture: picture), 1))
            for event in [Event.locked(for: 600), .slept, .woke, .unlocked] {
                screen.handle(event, at: 2)
                XCTAssertEqual(screen.status, event == .slept ? .asleep : .active)
            }
        }
    }

    /// Another user's screen says nothing about this one's lock or sleep. Only control of the iMac ends.
    func testFastUserSwitchingChangesNoStatus() {
        var screen = MacScreen()
        screen.handle(.locked(for: 600), at: 0)
        screen.handle(.switchedAway, at: 1)
        XCTAssertEqual(screen.status, .locked)
        screen.handle(.unlocked, at: 2)
        screen.handle(.switchedBack, at: 3)
        XCTAssertEqual(screen.status, .active)
    }
}
