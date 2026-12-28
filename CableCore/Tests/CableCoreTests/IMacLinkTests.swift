import CableCore
import XCTest

final class IMacLinkTests: XCTestCase {
    private func link(name: String = "iMac 5K", isApproved: Bool = true, search: IMacLink.Search = .found,
                      connection: IMacLink.Connection = .connected, picture: IMacLink.Picture = .on,
                      size: DisplaySize = DisplaySizes.standard, isDisplayOff: Bool = false,
                      isControlling: Bool = false) -> IMacLink {
        IMacLink(id: "a", name: name, isApproved: isApproved, isDisplayOff: isDisplayOff, isControlling: isControlling,
                 search: search, connection: connection, picture: picture, size: size)
    }

    private func assertStatus(_ link: IMacLink, _ menu: String, _ detail: String, _ action: LinkAction?,
                              isProblem: Bool = false, line: UInt = #line) {
        XCTAssertEqual(link.status, LinkStatus(menu: menu, detail: detail, action: action, isProblem: isProblem), line: line)
    }

    func testConnected() {
        XCTAssertEqual(link().status, LinkStatus(menu: "iMac 5K: connected", detail: "Connected · 2560 × 1440", action: .disconnect))
        assertStatus(link(size: DisplaySize(width: 3200, height: 1800)), "iMac 5K: connected", "Connected · 3200 × 1800", .disconnect)
    }

    func testNoCableHasNoName() {
        let detail = "Connect the Thunderbolt cable. If it's already in, check Thunderbolt Bridge in Network settings."
        for isDisplayOff in [false, true] {
            assertStatus(link(search: .noCable, connection: .lost, isDisplayOff: isDisplayOff), "No cable connection", detail, .openNetwork)
        }
    }

    func testLocalNetworkRefused() {
        assertStatus(link(search: .localNetworkRefused, connection: .connecting), "Local network not allowed",
                     "Lendlight can't look for the iMac. Allow it under Local Network.", .openLocalNetwork, isProblem: true)
    }

    func testLooking() {
        assertStatus(link(search: .looking, connection: .none), "Looking for the iMac…",
                     "Open Lendlight Display on the iMac. If it's open, check its window there.", nil)
    }

    func testDisplayOffWinsOverTheConnection() {
        for connection in [IMacLink.Connection.connecting, .lost, .connected, .none] {
            XCTAssertEqual(link(connection: connection, isDisplayOff: true).status.menu, "iMac 5K: display off")
            XCTAssertEqual(link(connection: connection, isDisplayOff: true).status.action, .connect)
        }
        assertStatus(link(isDisplayOff: true), "iMac 5K: display off", "Display off", .connect)
    }

    func testDisplayOffNeedsAnApproval() {
        XCTAssertEqual(link(isApproved: false, connection: .none, isDisplayOff: true).status.menu, "iMac 5K: ready")
    }

    func testOwnConnectionIsNotInUse() {
        for connection in [IMacLink.Connection.connected, .asking, .lost] {
            XCTAssertNotEqual(link(search: .busy, connection: connection).status.menu, "iMac 5K: in use", "\(connection)")
        }
        for connection in [IMacLink.Connection.none, .connecting, .refused(.busy)] {
            assertStatus(link(search: .busy, connection: connection), "iMac 5K: in use", "Another computer is using this iMac.", nil)
        }
        XCTAssertEqual(link(search: .busy, connection: .refused(.declined)).status.menu, "iMac 5K: declined")
    }

    /// The iMac may not have announced yet that it is in use.
    func testRefusedAsBusyIsInUse() {
        assertStatus(link(connection: .refused(.busy)), "iMac 5K: in use", "Another computer is using this iMac.", nil)
    }

    func testControllingWinsOverDisplayOff() {
        assertStatus(link(isDisplayOff: true, isControlling: true), "iMac 5K: controlling", "You're controlling this iMac.", .connect)
    }

    func testRefusals() {
        assertStatus(link(connection: .refused(.declined)), "iMac 5K: declined", "The iMac didn't allow this Mac.", .connect)
        assertStatus(link(connection: .refused(.version)), "iMac 5K: update needed",
                     "Install the same version of Lendlight on both Macs.", .connect, isProblem: true)
        assertStatus(link(connection: .refused(.badSignature)), "iMac 5K: couldn't be verified",
                     "The iMac couldn't be verified. Try again, or forget it and connect once more.", .connect, isProblem: true)
        for isApproved in [false, true] {
            assertStatus(link(isApproved: isApproved, connection: .refused(.unknown)), "iMac 5K: ready",
                         "Ready. The iMac asks once before the first connection.", .connect)
        }
        assertStatus(link(isApproved: false, connection: .none), "iMac 5K: ready",
                     "Ready. The iMac asks once before the first connection.", .connect)
    }

    func testMissingPictureNamesTheReason() {
        assertStatus(link(picture: .notAllowed), "iMac 5K: no picture", "Allow Screen Recording to show the picture.",
                     .allowScreenRecording, isProblem: true)
        assertStatus(link(picture: .failed), "iMac 5K: no picture", "macOS couldn't start the iMac's screen.",
                     .tryAgain, isProblem: true)
        // It matters only once there is a connection.
        XCTAssertEqual(link(connection: .lost, picture: .notAllowed).status.menu, "iMac 5K: reconnecting…")
    }

    func testWaitingForAllow() {
        assertStatus(link(isApproved: false, connection: .asking), "iMac 5K: click Allow on the iMac",
                     "Click Allow on the iMac. Its screen may need to be unlocked first.", .cancel)
    }

    func testConnectingAndReconnecting() {
        assertStatus(link(connection: .connecting), "iMac 5K: connecting…", "Connecting…", .cancel)
        assertStatus(link(connection: .lost), "iMac 5K: reconnecting…", "Reconnecting…", .disconnect)
    }

    /// An approved iMac was found, and the Mac connects in a moment.
    func testApprovedBeforeTheFirstTry() {
        assertStatus(link(connection: .none), "iMac 5K: connecting…", "Connecting…", .cancel)
    }

    func testNameIsCleaned() {
        XCTAssertEqual(link(name: "a\nb").status.menu, "a b: connected")
    }

    func testActionTitles() {
        let titles: [(LinkAction, String)] = [
            (.openLocalNetwork, "Open Settings…"), (.openNetwork, "Open Network Settings…"), (.connect, "Connect display"),
            (.disconnect, "Disconnect display"), (.cancel, "Cancel"), (.allowScreenRecording, "Allow…"), (.tryAgain, "Try again"),
        ]
        for (action, title) in titles { XCTAssertEqual(action.title, title) }
    }
}
