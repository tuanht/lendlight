import XCTest
import CableCore

final class ColorPolicyTests: XCTestCase {
    /// Five busy frames, the last one at 4/60 s.
    private func reduced() -> ColorPolicy {
        var p = ColorPolicy()
        for i in 0..<5 { _ = p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(i) / 60) }
        return p
    }

    func testFourBusyFramesStayFullColor() {
        var p = ColorPolicy()
        for round in 0..<3 {
            for i in 0..<4 {
                XCTAssertEqual(p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(round * 5 + i) / 60), .bgr24)
            }
            XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: false, at: Double(round * 5 + 4) / 60), .bgr24)
        }
    }

    func testFifthBusyFrameSwitchesToReduced() {
        var p = ColorPolicy()
        for i in 0..<4 { _ = p.frameArrived(linkBusy: true, fitsFullColor: true, at: Double(i) / 60) }
        XCTAssertEqual(p.frameArrived(linkBusy: true, fitsFullColor: true, at: 4.0 / 60), .nv12)
    }

    func testRepairAfterQuietPeriod() {
        var p = ColorPolicy()
        for i in 0..<5 { _ = p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(i) / 60) }
        p.sentReduced([4, 5])
        XCTAssertNil(p.tilesToRepair(at: 0.10))
        XCTAssertEqual(p.tilesToRepair(at: 0.25), [4, 5])
        XCTAssertNil(p.tilesToRepair(at: 0.30))
        XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: true, at: 0.31), .bgr24)
    }

    func testMotionThatOnlyFitsReducedStaysReduced() {
        var p = ColorPolicy()
        for i in 0..<5 { _ = p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(i) / 60) }
        p.sentReduced([4])
        for i in 5..<300 {
            XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: false, at: Double(i) / 60), .nv12)
            XCTAssertNil(p.tilesToRepair(at: Double(i) / 60))
        }
    }

    func testSmallChangesReturnToFullColor() {
        var p = reduced()
        p.sentReduced([1, 2])
        for i in 5..<13 {
            XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: true, at: Double(i) / 60), .nv12, "frame \(i)")
        }
        XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: true, at: 14.0 / 60), .bgr24)
        XCTAssertEqual(p.tilesToRepair(at: 14.0 / 60), [1, 2])
        XCTAssertNil(p.tilesToRepair(at: 1))
    }

    /// The capture needs a moment to change over, so reduced frames still come after the decision.
    func testTilesSentReducedAfterTheReturnAreRepairedToo() {
        var p = reduced()
        p.sentReduced([1])
        XCTAssertEqual(p.tilesToRepair(at: 0.25), [1])
        p.sentReduced([2])
        XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: true, at: 0.26), .bgr24)
        XCTAssertEqual(p.tilesToRepair(at: 0.30), [2])
        XCTAssertNil(p.tilesToRepair(at: 0.35))
    }

    func testSwitchesAgainAfterTheReturn() {
        var p = reduced()
        p.sentReduced([1])
        _ = p.tilesToRepair(at: 0.25)
        for i in 0..<4 { XCTAssertEqual(p.frameArrived(linkBusy: true, fitsFullColor: false, at: 1 + Double(i) / 60), .bgr24) }
        XCTAssertEqual(p.frameArrived(linkBusy: true, fitsFullColor: false, at: 1 + 4.0 / 60), .nv12)
    }

    /// The caller stops its timer by it, so that a still picture costs nothing.
    func testWaitsForQuietOnlyWhileSomethingIsReduced() {
        var p = ColorPolicy()
        XCTAssertFalse(p.isWaitingForQuiet)
        p = reduced()
        XCTAssertTrue(p.isWaitingForQuiet)
        p.sentReduced([1])
        XCTAssertNotNil(p.tilesToRepair(at: 0.25))
        XCTAssertFalse(p.isWaitingForQuiet)
        p.sentReduced([2])
        XCTAssertTrue(p.isWaitingForQuiet)
    }

    /// The numbers of the tiles mean other places then.
    func testAPictureOfAnotherSizeHasNothingToRepair() {
        var p = reduced()
        p.sentReduced([1])
        p.startPicture()
        p.sentReduced([2])
        XCTAssertEqual(p.tilesToRepair(at: 0.25), [2])
    }
}
