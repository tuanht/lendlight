import XCTest
import CableCore

final class FramePacerTests: XCTestCase {
    private let all = IndexSet(integersIn: 0 ..< 9)

    func testThirdFrameWaitsAndMerges() {
        var p = FramePacer(maxInFlight: 2)
        XCTAssertEqual(p.offer(dirty: [1]), [1])
        XCTAssertEqual(p.offer(dirty: [2]), [2])
        XCTAssertNil(p.offer(dirty: [3]))
        XCTAssertNil(p.offer(dirty: [4]))
        XCTAssertEqual(p.acknowledged(), [3, 4])
    }

    func testNothingDirtySendsNothing() {
        var p = FramePacer(maxInFlight: 2)
        for _ in 0 ..< 5 { XCTAssertNil(p.offer(dirty: [])) }
        XCTAssertEqual(p.offer(dirty: [1]), [1])
        XCTAssertEqual(p.offer(dirty: [2]), [2])
    }

    func testResetAsksForEveryTile() {
        var p = FramePacer(maxInFlight: 2)
        p.reset(all: all)
        XCTAssertEqual(p.offer(dirty: [1]), all)
        XCTAssertEqual(p.offer(dirty: [1]), [1])
    }

    func testFirstFrameAfterResetNeedsNoChange() {
        var p = FramePacer(maxInFlight: 2)
        p.reset(all: all)
        XCTAssertEqual(p.offer(dirty: []), all)
        XCTAssertNil(p.offer(dirty: []))
    }

    /// The frames in flight went to a connection that is gone, so nobody will confirm them.
    func testResetForgetsFramesInFlight() {
        var p = FramePacer(maxInFlight: 2)
        _ = p.offer(dirty: [1])
        _ = p.offer(dirty: [2])
        XCTAssertNil(p.offer(dirty: [3]))
        p.reset(all: all)
        XCTAssertNil(p.acknowledged(), "nothing is in flight, so nothing can be confirmed")
        XCTAssertEqual(p.offer(dirty: []), all)
        XCTAssertEqual(p.offer(dirty: [4]), [4])
        XCTAssertNil(p.offer(dirty: [5]))
    }

    func testAcknowledgedWithNothingHeldFreesASlot() {
        var p = FramePacer(maxInFlight: 2)
        _ = p.offer(dirty: [1])
        _ = p.offer(dirty: [2])
        XCTAssertNil(p.acknowledged())
        XCTAssertEqual(p.offer(dirty: [3]), [3])
        XCTAssertNil(p.offer(dirty: [4]))
    }

    func testTilesSentAfterAnAcknowledgementTakeItsSlot() {
        var p = FramePacer(maxInFlight: 1)
        _ = p.offer(dirty: [1])
        XCTAssertNil(p.offer(dirty: [2]))
        XCTAssertEqual(p.acknowledged(), [2])
        XCTAssertNil(p.offer(dirty: [3]))
        XCTAssertEqual(p.acknowledged(), [3])
        XCTAssertNil(p.acknowledged())
    }

    func testLimitIsTheOneGiven() {
        for limit in 1 ... 6 {
            var p = FramePacer(maxInFlight: limit)
            for tile in 0 ..< limit { XCTAssertEqual(p.offer(dirty: [tile]), [tile], "limit \(limit)") }
            XCTAssertNil(p.offer(dirty: [7]), "limit \(limit)")
            XCTAssertNil(p.offer(dirty: [8]), "limit \(limit)")
            XCTAssertEqual(p.acknowledged(), [7, 8], "limit \(limit)")
            XCTAssertNil(p.offer(dirty: [9]), "limit \(limit)")
        }
    }
}
