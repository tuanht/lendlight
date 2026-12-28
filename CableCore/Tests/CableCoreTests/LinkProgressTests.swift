import CableCore
import XCTest

final class LinkProgressTests: XCTestCase {
    /// After a try to `a`.
    private func trying() -> LinkProgress {
        var progress = LinkProgress()
        progress.trying("a")
        return progress
    }

    /// What the menu shows for an approved or unapproved iMac, with this progress.
    private func menu(_ progress: LinkProgress, isApproved: Bool = false, search: IMacLink.Search = .found) -> String {
        IMacLink(id: "a", name: "iMac", isApproved: isApproved, isDisplayOff: false, isControlling: false, search: search,
                 connection: progress.connection, picture: .on, size: DisplaySizes.standard).status.menu
    }

    func testFirstConnection() {
        var progress = LinkProgress()
        XCTAssertNil(progress.id)
        XCTAssertEqual(progress.connection, .none)
        progress.trying("a")
        XCTAssertEqual(progress.id, "a")
        XCTAssertEqual(progress.connection, .connecting)
        progress.asking()
        XCTAssertEqual(progress.connection, .asking)
        progress.connected()
        XCTAssertEqual(progress.connection, .connected)
    }

    func testConnectingStaysBetweenTwoTries() {
        var progress = trying()
        progress.failed(unprovenRefusal: nil, willRetry: true)
        XCTAssertEqual(progress.connection, .connecting)
        progress.failed(unprovenRefusal: nil, willRetry: false)
        XCTAssertEqual(progress.connection, .none)
    }

    func testLostUntilConnectedAgain() {
        var progress = trying()
        progress.connected()
        progress.ended(willRetry: true)
        XCTAssertEqual(progress.connection, .lost)
        progress.trying("a")
        progress.failed(unprovenRefusal: nil, willRetry: true)
        XCTAssertEqual(progress.connection, .lost)
        progress.looked(announced: [], ready: [], hasCable: true)
        XCTAssertEqual(progress.connection, .lost)
        progress.trying("a")
        progress.connected()
        XCTAssertEqual(progress.connection, .connected)
    }

    /// "Reconnecting…" is only for a cable that stayed in.
    func testPullingTheCableEndsLost() {
        var progress = trying()
        progress.connected()
        progress.ended(willRetry: true)
        progress.looked(announced: [], ready: [], hasCable: false)
        XCTAssertEqual(progress.connection, .none)
        progress.trying("a")
        XCTAssertEqual(progress.connection, .connecting)
    }

    func testEndWhileAskingIsNotLost() {
        var progress = trying()
        progress.asking()
        progress.ended(willRetry: true)
        XCTAssertEqual(progress.connection, .connecting)
        progress.asking()
        progress.ended(willRetry: false)
        XCTAssertEqual(progress.connection, .none)
    }

    func testAnotherIMacStartsAnew() {
        var progress = trying()
        progress.connected()
        progress.ended(willRetry: true)
        progress.trying("b")
        XCTAssertEqual(progress.id, "b")
        XCTAssertEqual(progress.connection, .connecting)
    }

    func testStopped() {
        var progress = trying()
        progress.connected()
        progress.stopped()
        XCTAssertEqual(progress.connection, .none)
    }

    // MARK: Refusals

    func testBusyEndsWhenTheIMacIsReady() {
        var progress = trying()
        progress.refused(.busy)
        progress.looked(announced: ["a"], ready: [], hasCable: true)
        XCTAssertEqual(progress.connection, .refused(.busy))
        XCTAssertEqual(menu(progress, search: .busy), "iMac: in use")
        progress.looked(announced: ["a", "b"], ready: ["b"], hasCable: true)
        XCTAssertEqual(progress.connection, .refused(.busy))
        progress.looked(announced: ["a"], ready: ["a"], hasCable: true)
        XCTAssertEqual(progress.connection, .none)
        XCTAssertEqual(menu(progress), "iMac: ready")
    }

    func testOtherRefusalsWaitForAClick() {
        for reason in [Reason.declined, .version, .badSignature, .unknown] {
            var progress = trying()
            progress.refused(reason)
            progress.looked(announced: ["a"], ready: ["a"], hasCable: true)
            XCTAssertEqual(progress.connection, .refused(reason))
            progress.looked(announced: [], ready: [], hasCable: false)
            XCTAssertEqual(progress.connection, .refused(reason))
        }
    }

    // MARK: Refusals without a proof

    /// An iMac with another version can't prove anything, so the user has to learn of it anyway.
    func testUnprovenVersionIsShownWhileTheMacTriesOn() {
        var progress = trying()
        progress.failed(unprovenRefusal: .version, willRetry: true)
        XCTAssertEqual(progress.connection, .refused(.version))
        XCTAssertEqual(menu(progress), "iMac: update needed")
        // It must not flicker with each try.
        progress.trying("a")
        XCTAssertEqual(progress.connection, .refused(.version))
        progress.looked(announced: ["a"], ready: ["a"], hasCable: true)
        XCTAssertEqual(progress.connection, .refused(.version))
        progress.connected()
        XCTAssertEqual(progress.connection, .connected)
        progress.ended(willRetry: true)
        XCTAssertEqual(progress.connection, .lost)
    }

    func testUnprovenVersionAfterALostConnection() {
        var progress = trying()
        progress.connected()
        progress.ended(willRetry: true)
        progress.trying("a")
        progress.failed(unprovenRefusal: .version, willRetry: true)
        XCTAssertEqual(progress.connection, .refused(.version))
    }

    /// Anybody could send them, and trying again can help.
    func testOtherUnprovenRefusalsAreNotShown() {
        var progress = trying()
        progress.failed(unprovenRefusal: .badSignature, willRetry: true)
        XCTAssertEqual(progress.connection, .connecting)
    }

    func testUnprovenVersionEnds() {
        func after(_ change: (inout LinkProgress) -> Void) -> IMacLink.Connection {
            var progress = trying()
            progress.failed(unprovenRefusal: .version, willRetry: true)
            change(&progress)
            return progress.connection
        }
        XCTAssertEqual(after { $0.trying("b") }, .connecting, "another iMac")
        XCTAssertEqual(after { $0.trying("b"); $0.trying("a") }, .connecting, "back from another iMac")
        XCTAssertEqual(after { $0.stopped() }, .none, "the user cancelled")
        XCTAssertEqual(after { $0.looked(announced: ["b"], ready: ["b"], hasCable: true) }, .connecting, "the iMac is gone")
        XCTAssertEqual(after { $0.asking() }, .asking, "the iMac answered")
        XCTAssertEqual(after { $0.refused(.declined) }, .refused(.declined), "the iMac refused with a proof")
        XCTAssertEqual(after { $0.failed(unprovenRefusal: nil, willRetry: true) }, .connecting, "another failure")
        XCTAssertEqual(after { $0.failed(unprovenRefusal: .version, willRetry: false) }, .none, "no other try")
    }
}
