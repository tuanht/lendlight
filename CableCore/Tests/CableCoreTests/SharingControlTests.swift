import CableCore
import XCTest

final class SharingControlTests: XCTestCase {
    private func ready(hasOtherScreen: Bool = true) -> SharingControl {
        var c = SharingControl()
        c.hasOtherScreen = hasOtherScreen
        c.became(isReady: true)
        return c
    }

    private func controlling(hasOtherScreen: Bool = true) -> SharingControl {
        var c = ready(hasOtherScreen: hasOtherScreen)
        c.began(at: 0)
        return c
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
        c.isScreenOff = true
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
        XCTAssertEqual(c.look(), .begin)
        c.began(at: 1)
        XCTAssertNil(c.look())
        c = ready()
        XCTAssertNil(c.look(), "with another screen, only the user begins")
        c = SharingControl()
        c.hasOtherScreen = false
        XCTAssertNil(c.look(), "not ready")
    }

    func testAloneTheShortcutConnectsTheDisplay() {
        var c = controlling(hasOtherScreen: false)
        XCTAssertEqual(c.ended(.shortcut, at: 5), .connectDisplay)
        XCTAssertNil(c.look(), "the display is on its way")
        c = controlling(hasOtherScreen: false)
        XCTAssertEqual(c.shortcutPressed(at: 5), .connectDisplay, "a password field hides it from the tap")
        XCTAssertNil(c.ended(.connection, at: 5.1))
        c = ready(hasOtherScreen: false)
        XCTAssertEqual(c.shortcutPressed(at: 5), .connectDisplay)
    }

    func testAloneItGoesOnAfterABreak() {
        for reason in [.silence, .connection, .screenOff, .stoppedByIMac, .noPermission, .noGuard] as [InputControl.End] {
            var c = controlling(hasOtherScreen: false)
            XCTAssertNil(c.ended(reason, at: 5))
            c.became(isReady: false)
            XCTAssertNil(c.look(), "\(reason)")
            c.became(isReady: true)
            XCTAssertEqual(c.look(), .begin, "\(reason)")
        }
        var c = controlling(hasOtherScreen: false)
        c.isScreenOff = true
        _ = c.ended(.screenOff, at: 5)
        XCTAssertNil(c.look(), "still locked")
        c.isScreenOff = false
        XCTAssertEqual(c.look(), .begin)
    }

    /// macOS turned the tap off because this app was too slow. Only a hand may try again.
    func testAStoppedTapWaitsForTheUser() {
        var c = controlling(hasOtherScreen: false)
        XCTAssertNil(c.ended(.tapStopped, at: 5))
        c.became(isReady: false)
        c.became(isReady: true)
        XCTAssertNil(c.look())
        c.hasOtherScreen = true
        XCTAssertEqual(c.shortcutPressed(at: 6), .begin)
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
