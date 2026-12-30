import CableCore
import XCTest

final class MacOverviewTests: XCTestCase {
    private let old = Peer(name: "iMac 5K", publicKey: Data([1])), new = Peer(name: "iMac 5K", publicKey: Data([2]))
    private let other = Peer(name: "Studio", publicKey: Data([3]))

    private func found(_ peer: Peer, isBusy: Bool = false) -> MacOverview.Found {
        MacOverview.Found(id: Identity.id(of: peer.publicKey), name: peer.name, isBusy: isBusy)
    }

    private func id(_ peer: Peer) -> String { Identity.id(of: peer.publicKey) }

    private func overview(found: [MacOverview.Found] = [], approved: [Peer] = [],
                          connection: (Peer, IMacLink.Connection)? = nil) -> MacOverview {
        var overview = MacOverview()
        overview.hasCable = true
        overview.found = found
        overview.approved = approved
        overview.id = connection.map { id($0.0) }
        overview.connection = connection?.1 ?? .none
        return overview
    }

    // MARK: The iMacs

    func testOneEntryForEachIMac() {
        let links = overview(found: [found(other), found(old)], approved: [old], connection: (old, .connected)).iMacs
        XCTAssertEqual(links.map(\.id), [id(old), id(other)])
        XCTAssertEqual(links.map(\.isApproved), [true, false])
        XCTAssertEqual(links.map(\.connection), [.connected, .none])
        XCTAssertEqual(links.map(\.status.menu), ["iMac 5K: connected", "Studio: ready"])
    }

    func testApprovedOneStaysWhenItIsNotFound() {
        var overview = overview(approved: [old])
        XCTAssertEqual(overview.iMacs.map(\.name), ["iMac 5K"])
        XCTAssertEqual(overview.iMacs[0].status.menu, "Looking for the iMac…")
        overview.hasCable = false
        XCTAssertEqual(overview.iMacs[0].status.menu, "No cable connection")
        overview.isLocalNetworkRefused = true
        XCTAssertEqual(overview.iMacs[0].status.menu, "Local network not allowed")
    }

    func testBusyOne() {
        XCTAssertEqual(overview(found: [found(old, isBusy: true)]).iMacs[0].status.menu, "iMac 5K: in use")
    }

    /// Bonjour can lose an entry for a moment.
    func testConnectedOneIsNotLookedFor() {
        XCTAssertEqual(overview(approved: [old], connection: (old, .connected)).iMacs[0].status.menu, "iMac 5K: connected")
        XCTAssertEqual(overview(approved: [old], connection: (old, .lost)).iMacs[0].status.menu, "Looking for the iMac…")
    }

    /// The Mac shows its display on one iMac at a time, and doesn't connect to the others by itself.
    func testOtherApprovedOneWaitsForAClick() {
        for connection in [IMacLink.Connection.connecting, .asking, .connected, .lost] {
            let links = overview(found: [found(old), found(other)], approved: [old, other], connection: (old, connection)).iMacs
            XCTAssertEqual(links[1].status.menu, "Studio: display off", "\(connection)")
            XCTAssertEqual(links[1].status.action, .connect)
        }
        let links = overview(found: [found(old), found(other)], approved: [old, other], connection: (old, .refused(.declined))).iMacs
        XCTAssertEqual(links[1].status.menu, "Studio: connecting…")
    }

    // MARK: The menu

    func testMenuOfOneIMac() {
        XCTAssertEqual(overview(found: [found(old)], approved: [old], connection: (old, .connected)).menu,
                       [.status("iMac 5K: connected"), .action(.disconnect, id: id(old))])
    }

    func testMenuWithoutAnIMac() {
        var overview = MacOverview()
        XCTAssertEqual(overview.menu, [.status("Looking for the iMac…")])
        overview.hasCable = false
        XCTAssertEqual(overview.menu, [.status("No cable connection"), .action(.openNetwork, id: "")])
    }

    /// The same line for each of them would say nothing.
    func testMenuLeavesOutThoseThatAreNotFound() {
        XCTAssertEqual(overview(found: [found(other)], approved: [old]).menu, [.status("Studio: ready"), .action(.connect, id: id(other))])
        XCTAssertEqual(overview(approved: [old, other]).menu, [.status("Looking for the iMac…")])
    }

    func testMenuShowsTheFirstProblem() {
        var overview = overview(found: [found(old)], approved: [old], connection: (old, .connected))
        overview.isCaptureAllowed = false
        overview.picture = .notAllowed
        XCTAssertEqual(overview.menu, [.status("iMac 5K: no picture"), .action(.allowScreenRecording, id: id(old)),
                                       .problem(.screenRecording)])
        overview.isLocalNetworkRefused = true
        XCTAssertEqual(overview.problems, [.screenRecording, .localNetwork])
        XCTAssertEqual(overview.menu.last, .problem(.screenRecording))
        overview.isCaptureAllowed = true
        XCTAssertEqual(overview.menu.last, .problem(.localNetwork))
    }

    // MARK: The icon

    func testIconWarnsWhenThePictureIsStopped() {
        let good = overview(found: [found(old)], approved: [old], connection: (old, .connected))
        XCTAssertFalse(good.isPictureStopped)
        var bad = good
        bad.isCaptureAllowed = false
        XCTAssertTrue(bad.isPictureStopped)
        bad = good
        bad.isLocalNetworkRefused = true
        XCTAssertTrue(bad.isPictureStopped)
        bad = good
        bad.picture = .failed
        XCTAssertTrue(bad.isPictureStopped)
        // Then nobody misses the picture.
        bad.isPaused = true
        XCTAssertFalse(bad.isPictureStopped)
        // It says nothing without a connection.
        bad.isPaused = false
        bad.connection = .connecting
        XCTAssertFalse(bad.isPictureStopped)
    }

    func testIconSaysTheStatusWithoutTheName() {
        XCTAssertEqual(overview(found: [found(old)], approved: [old], connection: (old, .connected)).iconDescription, "Lendlight, connected")
        XCTAssertEqual(MacOverview().iconDescription, "Lendlight, Looking for the iMac…")
        let two = overview(found: [found(old), found(other)], approved: [old, other], connection: (other, .connected))
        XCTAssertEqual(two.iconDescription, "Lendlight, connected")
    }

    // MARK: Changes

    func testNewApprovalReplacesOldEntryWithTheSameName() {
        let before = overview(found: [found(new), found(other)], approved: [old, other])
        XCTAssertEqual(overview(found: [found(new), found(other)], approved: [old, other, new]).changes(since: before),
                       MacOverview.Changes(hasNewApproval: true, replaced: [id(old)]))
    }

    func testOldEntryThatIsFoundStays() {
        let all = [found(old), found(new)]
        let changes = overview(found: all, approved: [old, new]).changes(since: overview(found: all, approved: [old]))
        XCTAssertEqual(changes, MacOverview.Changes(hasNewApproval: true, replaced: []))
    }

    func testNothingIsReplacedWithoutANewApproval() {
        XCTAssertEqual(overview(approved: [old, new]).changes(since: overview(approved: [new, old])), MacOverview.Changes())
        XCTAssertEqual(overview(approved: [old]).changes(since: overview(approved: [old, new])), MacOverview.Changes())
    }

    func testAnnouncesOnlyWhatChanged() {
        let before = overview(found: [found(old), found(other)], approved: [old], connection: (old, .connecting))
        var after = before
        after.connection = .connected
        XCTAssertEqual(after.announcements(since: before), ["iMac 5K: connected"])
        XCTAssertEqual(after.announcements(since: after), [])
        XCTAssertEqual(after.announcements(since: MacOverview()), ["iMac 5K: connected", "Studio: ready"])
        XCTAssertEqual(MacOverview().announcements(since: after), ["Looking for the iMac…"])
    }

    // MARK: Following

    func testFollowingInTheMenu() {
        var overview = overview(found: [found(old)], approved: [old], connection: (old, .connected))
        for situation in [FollowSituation.off, .following, .noScreen, .unavailable, .unreadable, .lidClosed, .mayTurnOnAgain] {
            overview.following = situation
            XCTAssertEqual(overview.problems, [])
        }
        overview.following = .failed
        XCTAssertEqual(overview.problems, [.followFailed])
        XCTAssertEqual(overview.menu.last, .problem(.followFailed))
        XCTAssertFalse(overview.isPictureStopped)
        overview.following = .paused
        XCTAssertEqual(overview.menu.last, .problem(.followPaused))
        overview.isCaptureAllowed = false
        XCTAssertEqual(overview.menu.last, .problem(.screenRecording))
    }

    func testFollowingIsAnnounced() {
        let before = overview(found: [found(old)], approved: [old], connection: (old, .connected))
        var now = before
        now.following = .failed
        XCTAssertEqual(now.announcements(since: before), [FollowSituation.failed.line])
        XCTAssertEqual(before.announcements(since: now), [])
    }

    // MARK: Sharing the keyboard and trackpad

    private func sharing(_ situation: SharingSituation, isControlling: Bool = false) -> MacOverview {
        var overview = overview(found: [found(old)], approved: [old], connection: (old, .connected))
        overview.isPaused = true
        overview.sharing = situation
        overview.isControlling = isControlling
        return overview
    }

    func testMenuOffersControlOnlyWhenReady() {
        XCTAssertEqual(sharing(.ready(.right)).menu, [.status("iMac 5K: display off"), .action(.connect, id: id(old)), .control])
        for situation in [.off, .needsAccessibility, .displayOn, .asking, .refused, .noPermissionOnIMac, .outdated] as [SharingSituation] {
            XCTAssertFalse(sharing(situation).menu.contains(.control), "\(situation)")
        }
        var on = sharing(.ready(.right))
        on.isPaused = false
        XCTAssertFalse(on.menu.contains(.control))
    }

    func testControlling() {
        let overview = sharing(.ready(.right), isControlling: true)
        XCTAssertEqual(overview.menu, [.status("iMac 5K: controlling"), .action(.connect, id: id(old))])
        XCTAssertEqual(overview.iMacs[0].status.detail, "You're controlling this iMac.")
    }

    func testControlStandsUnderTheConnectedOne() {
        var overview = sharing(.ready(.right))
        overview.found.append(found(other))
        XCTAssertEqual(overview.menu.firstIndex(of: .control), 2)
    }

    func testSharingProblemsInTheMenu() {
        XCTAssertEqual(sharing(.needsAccessibility).menu.last, .problem(.sharingHere))
        XCTAssertEqual(sharing(.noPermissionOnIMac).menu.last, .problem(.sharingOnIMac))
        XCTAssertEqual(sharing(.refused).problems, [])
        XCTAssertEqual(sharing(.off).problems, [])
    }

    func testSharingIsAnnounced() {
        XCTAssertEqual(sharing(.asking).announcements(since: sharing(.displayOn)), ["Click Allow on the iMac."])
        XCTAssertEqual(sharing(.asking).announcements(since: sharing(.asking)), [])
        XCTAssertEqual(sharing(.off).announcements(since: sharing(.asking)), [])
    }

    // MARK: Updates

    func testNoUpdateWhileTheDisplayIsInUse() {
        for connection in [IMacLink.Connection.connecting, .asking, .connected, .lost] {
            var overview = overview(approved: [old], connection: (old, connection))
            XCTAssertTrue(overview.isBusyForUpdate, "\(connection)")
            overview.isPaused = true
            XCTAssertFalse(overview.isBusyForUpdate, "\(connection), display off")
            overview.isControlling = true
            XCTAssertTrue(overview.isBusyForUpdate, "\(connection), controlling")
        }
    }

    func testUpdateWithoutAConnection() {
        XCTAssertFalse(overview(approved: [old]).isBusyForUpdate)
        XCTAssertFalse(overview(approved: [old], connection: (old, .refused(.version))).isBusyForUpdate)
    }
}
