import CableCore
import XCTest

final class IMacScreenTests: XCTestCase {
    private typealias Event = IMacScreen.Event

    /// A Mac connected at 0 and shows its picture. That woke the screen.
    private func shown() -> IMacScreen {
        var screen = IMacScreen()
        XCTAssertNil(screen.handle(.display(isOn: true), at: 0))
        XCTAssertEqual(screen.handle(.status(.active), at: 0), .wake)
        return screen
    }

    func testStaysAwakeWhileActiveOrLocked() {
        var screen = IMacScreen()
        XCTAssertFalse(screen.staysAwake)
        screen = shown()
        XCTAssertTrue(screen.staysAwake)
        XCTAssertNil(screen.handle(.status(.locked), at: 1))
        XCTAssertTrue(screen.staysAwake)
    }

    func testFollowsTheMacToSleepAndBack() {
        for status in [ScreenStatus.active, .locked] {
            var screen = shown()
            XCTAssertEqual(screen.handle(.status(.asleep), at: 20), .sleep)
            XCTAssertFalse(screen.staysAwake)
            XCTAssertEqual(screen.handle(.status(status), at: 21), .wake)
            XCTAssertTrue(screen.staysAwake)
            // The picture starts again.
            XCTAssertNil(screen.handle(.display(isOn: true), at: 22))
            XCTAssertTrue(screen.staysAwake)
        }
    }

    func testSleepsOnlyOnce() {
        var screen = shown()
        XCTAssertEqual(screen.handle(.status(.asleep), at: 20), .sleep)
        // The iMac's user may have woken it.
        XCTAssertNil(screen.handle(.status(.asleep), at: 40))
        XCTAssertNil(screen.handle(.tick, at: 60))
    }

    /// A sleeping Mac can wake for a moment without its display and connect again, while somebody uses the iMac.
    func testAConnectionThatStartsAsleepLeavesTheScreenAlone() {
        var screen = IMacScreen()
        XCTAssertNil(screen.handle(.display(isOn: true), at: 0))
        XCTAssertNil(screen.handle(.status(.asleep), at: 0))
        XCTAssertFalse(screen.staysAwake)
        XCTAssertEqual(screen.handle(.status(.locked), at: 5), .wake)
    }

    func testWithoutAPictureTheScreenBelongsToTheIMacsUser() {
        var screen = shown()
        XCTAssertNil(screen.handle(.display(isOn: false), at: 20))
        XCTAssertFalse(screen.staysAwake)
        for status in [ScreenStatus.asleep, .active, .locked, .asleep, .noPicture] {
            XCTAssertNil(screen.handle(.status(status), at: 40))
            XCTAssertFalse(screen.staysAwake)
        }
    }

    func testNoPictureLetsTheScreenGo() {
        var screen = shown()
        XCTAssertNil(screen.handle(.status(.noPicture), at: 20))
        XCTAssertFalse(screen.staysAwake)
        XCTAssertNil(screen.handle(.status(.asleep), at: 30))
        XCTAssertEqual(screen.handle(.status(.active), at: 40), .wake)
    }

    /// The Mac doesn't repeat its status then.
    func testShowingTheDisplayAgainWakes() {
        var screen = shown()
        _ = screen.handle(.display(isOn: false), at: 20)
        XCTAssertEqual(screen.handle(.display(isOn: true), at: 40), .wake)
        XCTAssertTrue(screen.staysAwake)
    }

    func testTheEndOfTheConnectionLetsTheScreenGo() {
        var screen = shown()
        XCTAssertNil(screen.handle(.ended, at: 20))
        XCTAssertFalse(screen.staysAwake)
        // The next one starts with nothing known.
        XCTAssertNil(screen.handle(.display(isOn: true), at: 40))
        XCTAssertFalse(screen.staysAwake)
        XCTAssertEqual(screen.handle(.status(.active), at: 40), .wake)
    }

    // MARK: No rapid loop

    func testSleepsAtMostOnceInTenSeconds() {
        var screen = shown()
        XCTAssertEqual(screen.handle(.status(.asleep), at: 20), .sleep)
        XCTAssertEqual(screen.handle(.status(.active), at: 21), .wake)
        XCTAssertNil(screen.handle(.status(.asleep), at: 22))
        XCTAssertFalse(screen.staysAwake)
        for time in 23 ..< 50 { XCTAssertNil(screen.handle(.tick, at: Double(time)), "somebody may use the iMac by now") }
    }

    func testAShortDelayStillSleeps() {
        var screen = shown()
        _ = screen.handle(.status(.asleep), at: 20)
        _ = screen.handle(.status(.active), at: 21)
        XCTAssertNil(screen.handle(.status(.asleep), at: 28.5))
        XCTAssertNil(screen.handle(.tick, at: 29.5))
        XCTAssertEqual(screen.handle(.tick, at: 30.5), .sleep)
    }

    /// The iMac's user asked for the picture of a Mac that sleeps.
    func testAsleepWhileOffThenOnLeavesTheScreenAlone() {
        var screen = shown()
        _ = screen.handle(.display(isOn: false), at: 20)
        XCTAssertNil(screen.handle(.status(.asleep), at: 40))
        XCTAssertNil(screen.handle(.display(isOn: true), at: 40))
        XCTAssertNil(screen.handle(.tick, at: 41))
        XCTAssertFalse(screen.staysAwake)
        XCTAssertEqual(screen.handle(.status(.active), at: 50), .wake)
    }

    func testALateSleepIsCalledOff() {
        for event in [Event.status(.active), .display(isOn: false), .ended] {
            var screen = shown()
            _ = screen.handle(.status(.asleep), at: 20)
            _ = screen.handle(.status(.active), at: 21)
            XCTAssertNil(screen.handle(.status(.asleep), at: 28.5))
            XCTAssertNotEqual(screen.handle(event, at: 29), .sleep)
            XCTAssertNotEqual(screen.handle(.tick, at: 30.2), .sleep, "\(event)")
        }
    }

    /// Also with a new connection each time.
    func testARapidLoopDoesLittle() {
        var screen = IMacScreen(), actions: [IMacScreen.Action] = []
        for step in 0 ..< 1000 {   // 100 seconds
            let time = Double(step) / 10
            for event in [Event.display(isOn: true), .status(.active), .status(.asleep), .ended] {
                if let action = screen.handle(event, at: time) { actions.append(action) }
            }
        }
        XCTAssertLessThanOrEqual(actions.filter { $0 == .sleep }.count, 10)
        XCTAssertLessThanOrEqual(actions.filter { $0 == .wake }.count, 20)
    }

    func testAWakeAfterASleepNeverWaits() {
        var screen = shown()
        XCTAssertEqual(screen.handle(.status(.asleep), at: 5), .sleep)
        XCTAssertEqual(screen.handle(.ended, at: 6), nil)
        _ = screen.handle(.display(isOn: true), at: 7)
        XCTAssertEqual(screen.handle(.status(.locked), at: 7), .wake)
    }

    // MARK: Keeping the iMac unlocked

    /// Nobody has used the iMac for a long time.
    private func unlocked(isOn: Bool = true) -> IMacScreen {
        var screen = IMacScreen()
        _ = screen.handle(.keepUnlocked(true), at: 0)
        _ = screen.handle(.display(isOn: isOn), at: 0)
        _ = screen.handle(.status(.active), at: 0)
        return screen
    }

    func testStandsByInsteadOfSleeping() {
        for isOn in [true, false] {
            var screen = unlocked(isOn: isOn)
            XCTAssertTrue(screen.staysAwake)
            XCTAssertFalse(screen.standsBy)
            XCTAssertNil(screen.handle(.status(.asleep), at: 100))
            XCTAssertTrue(screen.standsBy && screen.isDim && screen.staysAwake)
            XCTAssertNotEqual(screen.handle(.status(.locked), at: 200), .sleep)
            XCTAssertFalse(screen.standsBy || screen.isDim)
            XCTAssertTrue(screen.staysAwake)
        }
    }

    func testWithoutAPictureNothingWakesTheScreen() {
        var screen = IMacScreen()
        XCTAssertNil(screen.handle(.keepUnlocked(true), at: 0))
        XCTAssertNil(screen.handle(.display(isOn: false), at: 0))
        XCTAssertNil(screen.handle(.status(.active), at: 0))
        XCTAssertTrue(screen.staysAwake)
    }

    func testIsNotDimWhileSomebodyUsesTheIMac() {
        var screen = unlocked()
        _ = screen.handle(.unused(for: 5), at: 100)
        XCTAssertNil(screen.handle(.status(.asleep), at: 100))
        XCTAssertTrue(screen.standsBy)
        XCTAssertFalse(screen.isDim)
        XCTAssertNil(screen.handle(.unused(for: 60), at: 155))
        XCTAssertTrue(screen.isDim)
        XCTAssertNil(screen.handle(.unused(for: 0), at: 300))
        XCTAssertFalse(screen.isDim)
        XCTAssertTrue(screen.staysAwake)
    }

    func testTheEndWhileDimPutsTheScreenToSleep() {
        for event in [Event.ended, .keepUnlocked(false)] {
            var screen = unlocked()
            _ = screen.handle(.status(.asleep), at: 100)
            XCTAssertEqual(screen.handle(event, at: 200), .sleep)
            XCTAssertFalse(screen.standsBy || screen.isDim || screen.staysAwake)
        }
        var used = unlocked()
        _ = used.handle(.status(.asleep), at: 100)
        _ = used.handle(.unused(for: 0), at: 199)
        XCTAssertNil(used.handle(.ended, at: 200))
        XCTAssertFalse(used.staysAwake)
    }

    func testAMacThatConnectsAsleepIsLeftAlone() {
        var screen = IMacScreen()
        _ = screen.handle(.keepUnlocked(true), at: 0)
        _ = screen.handle(.display(isOn: true), at: 0)
        XCTAssertNil(screen.handle(.status(.asleep), at: 0))
        XCTAssertFalse(screen.standsBy || screen.isDim || screen.staysAwake)
    }
}
