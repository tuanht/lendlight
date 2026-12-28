import CableCore
import XCTest

final class MacLinkTests: XCTestCase {
    func testMacStates() {
        let states: [(MacLink.State, String, String)] = [
            (.notConnected, "MacBook Pro: not connected", "Not connected"),
            (.displayOn, "MacBook Pro: connected", "Connected"),
            (.displayOff, "MacBook Pro: display off", "Connected · display off"),
            (.controlling, "MacBook Pro: controlling this iMac", "Controlling this iMac"),
        ]
        for (state, menu, detail) in states {
            let link = MacLink(id: "a", name: "MacBook Pro", state: state)
            XCTAssertEqual(link.menu, menu)
            XCTAssertEqual(link.detail, detail)
        }
    }

    func testNameIsCleaned() {
        XCTAssertEqual(MacLink(id: "a", name: "a\nb", state: .displayOn).menu, "a b: connected")
        XCTAssertEqual(IMacNote.noPicture(name: "").text.prefix(12), "Unknown Mac ")
    }

    func testNotes() {
        XCTAssertEqual(IMacNote.localNetwork.text, "Your Mac can't find this iMac. Allow Lendlight Display under Local Network.")
        XCTAssertEqual(IMacNote.noPicture(name: "MacBook Pro").text, "MacBook Pro can't show its screen. Allow Screen Recording there. "
                           + "If it has no other screen, plug one in or use Screen Sharing.")
        XCTAssertEqual(IMacNote.displaySize.text, "Set this iMac's display to Default for a sharp picture.")
        XCTAssertEqual(IMacNote.automaticBrightness.text, "Turn on automatic brightness in Display settings.")
        XCTAssertEqual([IMacNote.localNetwork, .noPicture(name: "a"), .displaySize, .automaticBrightness].map(\.button),
                       ["Open Settings…", nil, "Open Display Settings…", "Open Display Settings…"])
    }
}
