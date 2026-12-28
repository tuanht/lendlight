import CableCore
import XCTest

final class FeelReportTests: XCTestCase {
    /// Movements of 1 point, 8 ms apart.
    private let sent = (1 ... 10).map { InputPacket(sequence: UInt32($0), nanos: UInt64($0) * 8_000_000, event: .move(dx: 1, dy: 0)) }

    private func report(_ played: [InputPacket], at times: [UInt64]? = nil) -> FeelReport {
        FeelReport(sent: sent, played: played, playedAt: times ?? played.map(\.nanos))
    }

    func testFeelReportFindsWhatIsMissing() {
        var played = sent
        played.remove(at: 7)
        played.swapAt(2, 3)
        let r = report(played)
        XCTAssertEqual(r.missing, 1)
        XCTAssertEqual(r.outOfOrder, 1)
        XCTAssertEqual(r.distanceError, 1, accuracy: 0.001)
    }

    func testFeelReportNeedsNoSharedClock() {
        for r in [report(sent, at: sent.map { $0.nanos + 5_000_000_000 }), report(sent, at: sent.map { $0.nanos &- 5_000_000_000 })] {
            XCTAssertEqual(r.unevenness99, 0)
            XCTAssertEqual(r.missing, 0)
            XCTAssertEqual(r.outOfOrder, 0)
            XCTAssertEqual(r.distanceError, 0)
        }
    }

    func testPlayedTwiceIsOutOfOrder() {
        let r = report(sent + [sent[9]])
        XCTAssertEqual(r.outOfOrder, 1)
        XCTAssertEqual(r.missing, 0)
        XCTAssertEqual(r.distanceError, 1, accuracy: 0.001)
    }

    /// There and back ends at the same place, so only the way shows the difference.
    func testASecondAccelerationShows() {
        func way(_ factor: Double) -> [InputPacket] {
            (0 ..< 20).map { InputPacket(sequence: UInt32($0), nanos: 0, event: .move(dx: ($0 < 10 ? 1 : -1) * factor, dy: 0)) }
        }
        XCTAssertEqual(FeelReport(sent: way(1), played: way(1.5), playedAt: []).distanceError, 5, accuracy: 0.001)
    }

    /// The iMac drops fractions of a point, but catches up.
    func testDroppedFractionsDoNotAddUp() {
        let slow = (0 ..< 100).map { InputPacket(sequence: UInt32($0), nanos: 0, event: .move(dx: 0.5, dy: 0)) }
        let whole = slow.map { InputPacket(sequence: $0.sequence, nanos: 0, event: .move(dx: $0.sequence % 2 == 0 ? 0 : 1, dy: 0)) }
        XCTAssertEqual(FeelReport(sent: slow, played: whole, playedAt: []).distanceError, 0.5, accuracy: 0.001)
    }

    func testScrollStepsCount() {
        let steps = (0 ..< 4).map {
            InputPacket(sequence: UInt32($0), nanos: 0, event: .scroll(ScrollStep(
                lineX: 0, lineY: 0, pointX: 0, pointY: 3, fixedX: 0, fixedY: 0, isContinuous: true, phase: .changed, momentum: .none)))
        }
        let r = FeelReport(sent: steps, played: Array(steps.dropLast()), playedAt: [])
        XCTAssertEqual(r.missing, 1)
        XCTAssertEqual(r.distanceError, 3, accuracy: 0.001)
    }

    func testUnevennessLeavesOutOneInAHundred() {
        let many = (0 ... 100).map { InputPacket(sequence: UInt32($0), nanos: UInt64($0) * 8_000_000, event: .move(dx: 1, dy: 0)) }
        var times = many.map(\.nanos)
        times[100] += 50_000_000
        XCTAssertEqual(FeelReport(sent: many, played: many, playedAt: times).unevenness99, 0, "one of 100 gaps")
        times[50] += 3_000_000
        XCTAssertEqual(FeelReport(sent: many, played: many, playedAt: times).unevenness99, 0.003, accuracy: 1e-9)
    }

    func testNothingToCompare() {
        for r in [FeelReport(sent: [], played: [], playedAt: []), report([sent[0]])] {
            XCTAssertEqual(r.unevenness99, 0)
            XCTAssertEqual(r.outOfOrder, 0)
        }
        XCTAssertEqual(report([]).missing, 10)
        XCTAssertEqual(report([]).distanceError, 10, accuracy: 0.001)
    }
}
