import CableCore
import XCTest

final class SharingControlTests: XCTestCase {
    /// Without another screen, that is known for a long time by second 0.
    private func ready(hasOtherScreen: Bool = true) -> SharingControl {
        var c = SharingControl()
        _ = c.look(hasOtherScreen: hasOtherScreen, isLidClosed: false, at: -100)
        _ = c.look(hasOtherScreen: hasOtherScreen, isLidClosed: false, at: -50)
        c.became(isReady: true)
        return c
    }

    private func controlling(hasOtherScreen: Bool = true) -> SharingControl {
        var c = ready(hasOtherScreen: hasOtherScreen)
        c.began(at: 0)
        return c
    }

    /// Looks on a Mac without a lid that has no other screen.
    private func lookAlone(_ c: inout SharingControl, at time: TimeInterval) -> SharingControl.Command? {
        c.look(hasOtherScreen: false, isLidClosed: false, at: time)
    }

    func testTheShortcutSwitchesEitherWay() {
        var c = ready()
        XCTAssertEqual(c.shortcutPressed(at: 10), .begin)
        c.began(at: 10.01)
        XCTAssertEqual(c.shortcutPressed(at: 12), .end)
        XCTAssertNil(c.ended(.app, at: 12.01))
        XCTAssertEqual(c.shortcutPressed(at: 14), .begin)
    }

    func testNothingBeginsUnlessReady() {
        var c = SharingControl()
        XCTAssertNil(c.shortcutPressed(at: 1))
        XCTAssertNil(c.start(at: 2))
        c.became(isReady: true)
        c.screenChanged(isOff: true, at: 2)
        XCTAssertNil(c.shortcutPressed(at: 3))
        XCTAssertNil(c.start(at: 4))
    }

    /// The menu is open, and both the menu and the global shortcut get the press.
    func testOnePressCountsOnce() {
        var c = ready()
        XCTAssertEqual(c.start(at: 10), .begin)
        c.began(at: 10.01)
        XCTAssertNil(c.shortcutPressed(at: 10.02))
        XCTAssertTrue(c.isControlling)

        c = ready()
        XCTAssertEqual(c.shortcutPressed(at: 10), .begin)
        c.began(at: 10.01)
        XCTAssertNil(c.start(at: 10.02))
        XCTAssertNil(c.start(at: 20))

        // The tap ended control with the same press.
        c = controlling()
        XCTAssertNil(c.ended(.shortcut, at: 10))
        XCTAssertNil(c.shortcutPressed(at: 10.01))
    }

    // MARK: A Mac with no other screen

    func testAloneItBeginsAtOnce() {
        var c = ready(hasOtherScreen: false)
        XCTAssertTrue(c.isAlone)
        XCTAssertEqual(lookAlone(&c, at: 0), .begin)
        c.began(at: 1)
        XCTAssertNil(lookAlone(&c, at: 2))
        c = ready()
        XCTAssertFalse(c.isAlone)
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 100), "with another screen, only the user begins")
        c = SharingControl()
        _ = lookAlone(&c, at: 0)
        XCTAssertNil(lookAlone(&c, at: 100), "not ready")
    }

    /// A monitor that sleeps, or is switched to another computer, can be gone for a moment.
    func testAMonitorThatDropsForASecondChangesNothing() {
        var c = ready()
        for time in stride(from: 0.0, through: 60, by: 4) {
            XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: time))
            for part in [0.5, 1.5, 3] { XCTAssertNil(lookAlone(&c, at: time + part)) }
            XCTAssertFalse(c.isAlone)
        }
        XCTAssertEqual(c.shortcutPressed(at: 63.5), .begin, "the shortcut does what it did before")

        c = controlling()
        XCTAssertNil(lookAlone(&c, at: 1))
        XCTAssertEqual(c.shortcutPressed(at: 1.5), .end)
    }

    func testAloneAfterThreeSecondsWithoutABreak() {
        var c = ready()
        XCTAssertNil(lookAlone(&c, at: 10))
        XCTAssertNil(lookAlone(&c, at: 12.9))
        XCTAssertEqual(lookAlone(&c, at: 13), .begin)
        XCTAssertTrue(c.isAlone)
    }

    /// Its screen is gone some time before macOS says that the screens sleep, and nobody sees either Mac's pointer.
    func testAClosedLidNeverBeginsControl() {
        var c = ready()
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 0))
        for time in 1 ... 30 { XCTAssertNil(c.look(hasOtherScreen: false, isLidClosed: true, at: Double(time))) }
        var pressed = c
        XCTAssertEqual(pressed.shortcutPressed(at: 31), .connectDisplay)
        XCTAssertNil(c.look(hasOtherScreen: false, isLidClosed: false, at: 32), "the lid opens before its screen is there")
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 33))
    }

    func testAScreenThatAppearsEndsWhatBeganByItself() {
        var c = ready(hasOtherScreen: false)
        XCTAssertEqual(lookAlone(&c, at: 0), .begin)
        c.began(at: 0.1)
        XCTAssertEqual(c.look(hasOtherScreen: true, isLidClosed: false, at: 5), .end)
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 5.1), "once")
        XCTAssertNil(c.ended(.app, at: 5.2))
        XCTAssertNil(lookAlone(&c, at: 6))
        XCTAssertEqual(lookAlone(&c, at: 9), .begin, "the screen is gone for good")

        // It appears before control has begun.
        c = ready(hasOtherScreen: false)
        XCTAssertEqual(lookAlone(&c, at: 0), .begin)
        XCTAssertEqual(c.look(hasOtherScreen: true, isLidClosed: false, at: 0.1), .end)
    }

    func testAScreenThatAppearsLeavesTheUsersControlAlone() {
        var c = ready()
        XCTAssertEqual(c.start(at: 0), .begin)
        c.began(at: 0.1)
        XCTAssertNil(lookAlone(&c, at: 1))
        XCTAssertNil(lookAlone(&c, at: 5))
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 6))

        // The one that began by itself was refused. Later, the pointer went through the edge.
        c = ready(hasOtherScreen: false)
        XCTAssertEqual(lookAlone(&c, at: 0), .begin)
        _ = c.look(hasOtherScreen: true, isLidClosed: false, at: 1)
        c.began(at: 5)
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 6))
    }

    func testAloneTheShortcutConnectsTheDisplay() {
        var c = controlling(hasOtherScreen: false)
        XCTAssertEqual(c.ended(.shortcut, at: 5), .connectDisplay)
        XCTAssertNil(lookAlone(&c, at: 6), "the display is on its way")
        c = controlling(hasOtherScreen: false)
        XCTAssertEqual(c.shortcutPressed(at: 5), .connectDisplay, "a password field hides it from the tap")
        XCTAssertNil(c.ended(.connection, at: 5.1))
        c = ready(hasOtherScreen: false)
        XCTAssertEqual(c.shortcutPressed(at: 5), .connectDisplay)
    }

    /// The iMac's user stopped it, or a permission is gone. The display is the only way to see anything then.
    func testAloneTheShortcutConnectsTheDisplayAlsoWhenNotReady() {
        var c = controlling(hasOtherScreen: false)
        _ = c.ended(.stoppedByIMac, at: 5)
        c.became(isReady: false)
        XCTAssertEqual(c.shortcutPressed(at: 6), .connectDisplay)
        XCTAssertNil(c.shortcutPressed(at: 6.1), "one press")
    }

    func testAloneItGoesOnAfterABreak() {
        for reason in [.silence, .connection, .stoppedByIMac, .noPermission, .noGuard] as [InputControl.End] {
            var c = controlling(hasOtherScreen: false)
            XCTAssertNil(c.ended(reason, at: 5))
            c.became(isReady: false)
            XCTAssertNil(lookAlone(&c, at: 6), "\(reason)")
            c.became(isReady: true)
            XCTAssertEqual(lookAlone(&c, at: 7), .begin, "\(reason)")
        }
    }

    /// A monitor may need a moment after the Mac woke or was unlocked.
    func testAloneItWaitsAfterTheLock() {
        var c = controlling(hasOtherScreen: false)
        c.screenChanged(isOff: true, at: 5)
        _ = c.ended(.screenOff, at: 5)
        XCTAssertNil(lookAlone(&c, at: 50), "still locked")
        c.screenChanged(isOff: false, at: 60)
        XCTAssertNil(lookAlone(&c, at: 61))
        XCTAssertEqual(c.shortcutPressed(at: 62), .connectDisplay)
        c = controlling(hasOtherScreen: false)
        c.screenChanged(isOff: true, at: 5)
        _ = c.ended(.screenOff, at: 5)
        c.screenChanged(isOff: false, at: 60)
        c.screenChanged(isOff: false, at: 62)
        XCTAssertEqual(lookAlone(&c, at: 63), .begin, "macOS may say it twice")
    }

    /// macOS turned the tap off because this app was too slow. Only a hand may try again.
    func testAStoppedTapWaitsForTheUser() {
        var c = controlling(hasOtherScreen: false)
        XCTAssertNil(c.ended(.tapStopped, at: 5))
        c.became(isReady: false)
        c.became(isReady: true)
        XCTAssertNil(lookAlone(&c, at: 6))
        XCTAssertNil(c.look(hasOtherScreen: true, isLidClosed: false, at: 7))
        XCTAssertEqual(c.shortcutPressed(at: 8), .begin)
    }

    // MARK: Password fields

    func testAPasswordFieldLosesTheFocusFirst() {
        var check = SecureInputCheck()
        XCTAssertNil(check.look(isOn: false))
        XCTAssertEqual(check.look(isOn: true), .takeFocus)
        XCTAssertNil(check.look(isOn: false), "that helped")
        XCTAssertEqual(check.look(isOn: true), .takeFocus, "another one")
        XCTAssertEqual(check.look(isOn: true), .showProblem)
        XCTAssertNil(check.look(isOn: true))
        XCTAssertEqual(check.look(isOn: false), .hideProblem)
        XCTAssertNil(check.look(isOn: false))
    }

    /// Command-Tab does it, because the keys stay on this Mac. What is typed next must not go into that app.
    func testThePanelTakesALostFocusBack() {
        var check = SecureInputCheck()
        XCTAssertEqual(check.look(isOn: true, hasFocus: false), .takeFocus)
        XCTAssertEqual(check.look(isOn: true, hasFocus: true), .showProblem)
        XCTAssertNil(check.look(isOn: true, hasFocus: true))
        XCTAssertEqual(check.look(isOn: true, hasFocus: false), .takeFocus)
        XCTAssertNil(check.look(isOn: true, hasFocus: true), "the problem still shows")
        XCTAssertEqual(check.look(isOn: false, hasFocus: true), .hideProblem)
    }

    func testThePanelDoesNotFightForTheFocus() {
        var check = SecureInputCheck()
        _ = check.look(isOn: true, hasFocus: false)
        XCTAssertEqual(check.look(isOn: true, hasFocus: false), .showProblem)
        let refused = (0 ..< 50).filter { _ in check.look(isOn: true, hasFocus: false) == .takeFocus }.count
        XCTAssertEqual(refused, 1, "macOS doesn't give it")

        check = SecureInputCheck()
        _ = check.look(isOn: true, hasFocus: false)
        _ = check.look(isOn: true, hasFocus: true)
        let stolen = (0 ..< 50).filter { check.look(isOn: true, hasFocus: $0 % 2 == 1) == .takeFocus }.count
        XCTAssertEqual(stolen, 5, "another app takes it each time")
    }

    func testPanelTexts() {
        let normal = ControlPanelText(name: "iMac 5K\n", connectsDisplay: false)
        XCTAssertEqual(normal.title, "Controlling iMac 5K")
        XCTAssertEqual(normal.shortcut, "Control-Option-Command-K brings you back")
        XCTAssertEqual(ControlPanelText(name: "iMac", connectsDisplay: true).shortcut,
                       "Control-Option-Command-K connects the display again.")
        XCTAssertEqual(ControlPanelText.typingBlocked, "A password field on this Mac is holding the keyboard. "
            + "The trackpad works, but typing doesn't reach the iMac.")
    }
}
