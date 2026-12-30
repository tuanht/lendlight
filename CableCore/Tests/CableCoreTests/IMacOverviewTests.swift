import CableCore
import XCTest

final class IMacOverviewTests: XCTestCase {
    private let book = Peer(name: "MacBook Pro", publicKey: Data([1])), mini = Peer(name: "Mac mini", publicKey: Data([2]))

    private func id(_ peer: Peer) -> String { Identity.id(of: peer.publicKey) }

    private func overview(approved: [Peer] = [], connected: (Peer, ConnectedMac.Display)? = nil) -> IMacOverview {
        var overview = IMacOverview()
        overview.hasCable = true
        overview.approved = approved
        overview.connected = connected.map { ConnectedMac(id: id($0.0), name: $0.0.name, display: $0.1) }
        return overview
    }

    // MARK: The Macs

    func testOneGroupForEachApprovedMac() {
        let macs = overview(approved: [book, mini], connected: (mini, .off)).macs
        XCTAssertEqual(macs.map(\.id), [id(book), id(mini)])
        XCTAssertEqual(macs.map(\.detail), ["Not connected", "Connected · display off"])
    }

    func testActionForEachState() {
        func action(_ display: ConnectedMac.Display) -> MacLink.Action? {
            overview(approved: [book], connected: (book, display)).macs[0].action
        }
        XCTAssertEqual(action(.on), .hideDisplay)
        XCTAssertEqual(action(.off), .showDisplay)
        XCTAssertNil(overview(approved: [book]).macs[0].action)
        XCTAssertEqual(MacLink.Action.showDisplay.title, "Show its screen")
        XCTAssertEqual(MacLink.Action.hideDisplay.title, "Disconnect display")
    }

    /// The Mac still prepares its display, so there is no screen to ask for.
    func testUnknownDisplayCountsAsOn() {
        let overview = overview(approved: [book], connected: (book, .unknown))
        XCTAssertEqual(overview.macs[0].detail, "Connected")
        XCTAssertEqual(overview.macs[0].action, .hideDisplay)
        XCTAssertEqual(overview.menu, [.status("MacBook Pro: connected")])
    }

    func testTextWithoutAnyMac() {
        var overview = overview()
        XCTAssertEqual(overview.emptyText, "Open Lendlight on your Mac and click Connect display.")
        overview.hasCable = nil
        XCTAssertEqual(overview.emptyText, "Open Lendlight on your Mac and click Connect display.")
        overview.hasCable = false
        XCTAssertEqual(overview.emptyText, "Connect the Thunderbolt cable.")
    }

    // MARK: The menu

    func testMenuOffersTheScreenOnlyWithTheDisplayOff() {
        XCTAssertEqual(overview(approved: [book]).menu, [.status("MacBook Pro: not connected")])
        XCTAssertEqual(overview(approved: [book], connected: (book, .on)).menu, [.status("MacBook Pro: connected")])
        XCTAssertEqual(overview(approved: [book], connected: (book, .off)).menu,
                       [.status("MacBook Pro: display off"), .showDisplay("Show MacBook Pro's screen", id: id(book))])
    }

    func testMenuLeavesOutOthersWhileOneIsConnected() {
        XCTAssertEqual(overview(approved: [book, mini], connected: (mini, .on)).menu, [.status("Mac mini: connected")])
        XCTAssertEqual(overview(approved: [book, mini]).menu,
                       [.status("MacBook Pro: not connected"), .status("Mac mini: not connected")])
    }

    func testMenuWithoutAnyMac() {
        XCTAssertEqual(overview().menu, [.status("Open Lendlight on your Mac and click Connect display.")])
    }

    func testMenuEndsWithTheProblem() {
        var overview = overview(approved: [book])
        overview.isLocalNetworkRefused = true
        XCTAssertEqual(overview.menu, [.status("MacBook Pro: not connected"), .problem("Allow Local Network…")])
    }

    func testNamesInTheMenuAreCleaned() {
        let odd = Peer(name: "a\nb", publicKey: Data([3]))
        XCTAssertEqual(overview(approved: [odd], connected: (odd, .off)).menu,
                       [.status("a b: display off"), .showDisplay("Show a b's screen", id: id(odd))])
    }

    // MARK: Notes

    func testNotes() {
        var overview = overview()
        XCTAssertEqual(overview.notes, [])
        overview.screenSize = DisplaySizes.standard
        XCTAssertEqual(overview.notes, [])
        overview.screenSize = DisplaySize(width: 2880, height: 1620)
        XCTAssertEqual(overview.notes, [.displaySize])
        overview.isLocalNetworkRefused = true
        XCTAssertEqual(overview.notes, [.localNetwork, .displaySize])
    }

    func testNoteWhenTheMacCannotShowItsScreen() {
        var overview = overview(approved: [book, mini], connected: (book, .off))
        XCTAssertEqual(overview.notes, [])
        XCTAssertFalse(overview.isPictureStopped)
        overview.connected = ConnectedMac(id: id(book), name: "Book\n2", display: .off, cannotShow: true)
        XCTAssertEqual(overview.notes, [.noPicture(name: "Book\n2")])
        XCTAssertEqual(overview.notes.first?.text, "Book 2 can't show its screen. Allow Screen Recording there. "
            + "If it has no other screen, plug one in or use Screen Sharing.")
        XCTAssertTrue(overview.isPictureStopped)
        overview.isLocalNetworkRefused = true
        overview.screenSize = DisplaySize(width: 2880, height: 1620)
        XCTAssertEqual(overview.notes, [.localNetwork, .noPicture(name: "Book\n2"), .displaySize])
    }

    // MARK: The icon

    func testIconWarnsOnlyWhenNoMacCanConnect() {
        var overview = overview(approved: [book])
        XCTAssertFalse(overview.isPictureStopped)
        overview.isLocalNetworkRefused = true
        XCTAssertTrue(overview.isPictureStopped)
        overview.connected = ConnectedMac(id: id(book), name: book.name, display: .on)
        XCTAssertFalse(overview.isPictureStopped)
        overview.isLocalNetworkRefused = false
        overview.connected = nil
        overview.screenSize = DisplaySize(width: 1600, height: 900)
        XCTAssertFalse(overview.isPictureStopped)
    }

    func testIconDescription() {
        XCTAssertEqual(overview().iconDescription, "Lendlight, not connected")
        XCTAssertEqual(overview(approved: [book]).iconDescription, "Lendlight, not connected")
        XCTAssertEqual(overview(approved: [book], connected: (book, .on)).iconDescription, "Lendlight, connected")
        XCTAssertEqual(overview(approved: [book, mini], connected: (mini, .off)).iconDescription, "Lendlight, display off")
    }

    // MARK: Changes

    func testNewApproval() {
        XCTAssertTrue(overview(approved: [book]).hasNewApproval(since: overview()))
        XCTAssertTrue(overview(approved: [mini]).hasNewApproval(since: overview(approved: [book])))
        XCTAssertFalse(overview(approved: [book]).hasNewApproval(since: overview(approved: [book, mini])))
        let renamed = Peer(name: "Another name", publicKey: book.publicKey)
        XCTAssertFalse(overview(approved: [renamed]).hasNewApproval(since: overview(approved: [book])))
    }

    func testWindowOpensAtLaunchOnlyWithoutApproval() {
        XCTAssertTrue(overview().opensWindowAtLaunch)
        XCTAssertFalse(overview(approved: [book]).opensWindowAtLaunch)
    }

    func testAnnouncements() {
        let before = overview(approved: [book, mini])
        XCTAssertEqual(before.announcements(since: before), [])
        XCTAssertEqual(overview(approved: [book, mini], connected: (book, .on)).announcements(since: before), ["MacBook Pro: connected"])
        XCTAssertEqual(overview().announcements(since: before), ["Open Lendlight on your Mac and click Connect display."])
        var refused = before
        refused.isLocalNetworkRefused = true
        XCTAssertEqual(refused.announcements(since: before), [IMacNote.localNetwork.text])
    }

    // MARK: Brightness

    func testAutomaticBrightnessThatStayedOff() {
        var overview = overview(approved: [book])
        overview.needsAutomaticBrightness = true
        XCTAssertEqual(overview.notes, [.automaticBrightness])
        XCTAssertEqual(overview.menu.last, .problem("Turn on automatic brightness in Display settings"))
        XCTAssertFalse(overview.isPictureStopped)
        overview.isLocalNetworkRefused = true
        XCTAssertEqual(overview.notes, [.localNetwork, .automaticBrightness])
        XCTAssertEqual(overview.menu.filter { if case .problem = $0 { true } else { false } }, [.problem("Allow Local Network…")])
    }

    // MARK: Control

    private func controlled(_ answer: Bool?, isControlling: Bool = false, isAllowed: Bool = true) -> IMacOverview {
        let mac = Peer(name: "MacBook Pro", publicKey: Data([7])), id = Identity.id(of: mac.publicKey)
        var overview = IMacOverview()
        overview.approved = [mac]
        overview.connected = ConnectedMac(id: id, name: mac.name, display: .off, isControlling: isControlling)
        overview.controlAnswers = answer.map { [id: $0] } ?? [:]
        overview.isAccessibilityAllowed = isAllowed
        return overview
    }

    func testTheSwitchShowsOnceTheMacAsked() {
        XCTAssertNil(controlled(nil).macs[0].mayControl)
        XCTAssertEqual(controlled(false).macs[0].mayControl, false)
        XCTAssertEqual(controlled(true).macs[0].mayControl, true)
    }

    func testAccessibilityShowsOnceAMacMayControl() {
        XCTAssertFalse(controlled(nil).showsAccessibility)
        XCTAssertFalse(controlled(false).showsAccessibility)
        XCTAssertTrue(controlled(true).showsAccessibility)
        XCTAssertEqual(controlled(true, isAllowed: false).menu.last, .problem("Allow Accessibility…"))
        XCTAssertFalse(controlled(false, isAllowed: false).menu.contains(.problem("Allow Accessibility…")))
    }

    func testWhileControlled() {
        let overview = controlled(true, isControlling: true), id = overview.macs[0].id
        XCTAssertTrue(overview.isControlled)
        XCTAssertEqual(overview.macs[0].detail, "Controlling this iMac")
        XCTAssertEqual(overview.menu, [.status("MacBook Pro: controlling this iMac"), .showDisplay("Show MacBook Pro's screen", id: id),
                                       .stopControl("Stop MacBook Pro controlling this iMac", id: id)])
        XCTAssertEqual(overview.iconDescription, "Lendlight, controlled by MacBook Pro")
        XCTAssertFalse(controlled(true).isControlled)
        XCTAssertEqual(controlled(true).menu.count, 2)
    }

    // MARK: Updates

    func testNoUpdateWhileTheIMacIsInUse() {
        XCTAssertTrue(overview(approved: [book], connected: (book, .on)).isBusyForUpdate(keepsUnlocked: false))
        XCTAssertTrue(overview(approved: [book], connected: (book, .unknown)).isBusyForUpdate(keepsUnlocked: false))
        XCTAssertFalse(overview(approved: [book], connected: (book, .off)).isBusyForUpdate(keepsUnlocked: false))
        var controlled = overview(approved: [book])
        controlled.connected = ConnectedMac(id: id(book), name: book.name, display: .off, isControlling: true)
        XCTAssertTrue(controlled.isBusyForUpdate(keepsUnlocked: false))
    }

    /// The iMac could lock itself during the update.
    func testNoUpdateWhileItKeepsTheIMacUnlocked() {
        XCTAssertTrue(overview(approved: [book], connected: (book, .off)).isBusyForUpdate(keepsUnlocked: true))
        XCTAssertFalse(overview(approved: [book]).isBusyForUpdate(keepsUnlocked: true))
    }
}
