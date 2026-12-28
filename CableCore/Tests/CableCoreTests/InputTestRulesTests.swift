import CableCore
import CoreGraphics
import XCTest

/// What the test on both Macs works out from its numbers.
final class InputTestRulesTests: XCTestCase {
    // MARK: Fine movement

    private func movement(deltas: (Int) -> Double, unaccelerated: (Int) -> Double) -> FineMovement {
        var m = FineMovement()
        // 0.3 points each, so the pointer travels 29.7 points after the first event.
        for step in 0 ..< 100 {
            m.add(deltas: CGVector(dx: deltas(step), dy: 0), unaccelerated: CGVector(dx: unaccelerated(step), dy: 0),
                  location: CGPoint(x: 500 + Double(step) * 0.3, y: 400))
        }
        return m
    }

    func testTheFirstSourceThatIsFineAndAddsUp() {
        XCTAssertEqual(movement(deltas: { _ in 0.3 }, unaccelerated: { _ in 0.3 }).best, .deltas)
        // Whole points that catch up: right in total, but too coarse.
        let whole = { (step: Int) in (Double(step + 1) * 0.3).rounded(.down) - (Double(step) * 0.3).rounded(.down) }
        XCTAssertEqual(movement(deltas: whole, unaccelerated: { _ in 0.3 }).best, .location)
        XCTAssertEqual(movement(deltas: { _ in 0.1 }, unaccelerated: { _ in 0.1 }).best, .location, "fine, but not the way of the pointer")
    }

    func testNoneWhenThePointerMovesInWholePoints() {
        var m = FineMovement()
        for step in 0 ..< 50 { m.add(deltas: CGVector(dx: 1, dy: 0), unaccelerated: CGVector(dx: 0.4, dy: 0), location: CGPoint(x: step, y: 0)) }
        XCTAssertNil(m.best)
        XCTAssertNil(FineMovement().best)
        XCTAssertEqual(m.findings.map(\.isFine), [false, false, true])
        XCTAssertEqual(m.findings.map(\.addsUp), [true, true, false])
    }

    // MARK: Rate

    func testRateLeavesOutThePauses() {
        var rate = EventRate()
        XCTAssertNil(rate.perSecond)
        for stroke in 0 ..< 3 { for step in 0 ..< 50 { rate.add(at: UInt64(stroke) * 5_000_000_000 + UInt64(step) * 8_000_000) } }
        XCTAssertEqual(rate.perSecond ?? 0, 125, accuracy: 0.01)
    }

    func testShareOfTimes() {
        var times = Durations()
        XCTAssertNil(times.seconds(share: 0.5))
        for ms in 1 ... 100 as ClosedRange<UInt64> { times.add(from: 0, to: ms * 1_000_000) }
        XCTAssertEqual(times.seconds(share: 0.5) ?? 0, 0.050, accuracy: 1e-9)
        XCTAssertEqual(times.seconds(share: 0.99) ?? 0, 0.099, accuracy: 1e-9)
        XCTAssertEqual(times.count, 100)
    }

    // MARK: What was sent, and what came back

    private func move(_ sequence: UInt32) -> InputPacket {
        InputPacket(sequence: sequence, nanos: UInt64(sequence) * 8_000_000, event: .move(dx: 1, dy: 0))
    }

    func testAnswersAreCounted() {
        var tally = SentTally()
        for number in 1 ... 10 as ClosedRange<UInt32> { tally.sent(move(number), at: move(number).nanos + 100_000) }
        for number in 1 ... 9 as ClosedRange<UInt32> { tally.played(number, at: move(number).nanos + 2_000_000) }
        XCTAssertEqual(tally.count, 10)
        XCTAssertEqual(tally.report.missing, 1)
        XCTAssertEqual(tally.report.outOfOrder, 0)
        XCTAssertEqual(tally.answers.seconds(share: 0.5) ?? 0, 0.002, accuracy: 1e-9)
        XCTAssertEqual(tally.sending.seconds(share: 0.5) ?? 0, 0.0001, accuracy: 1e-9)
    }

    /// Nothing that somebody types may stay anywhere, not even in a test.
    func testOnlyMovementsAndScrollingAreKept() {
        var tally = SentTally()
        for event in [.key(usage: 0x070004, isDown: true, isRepeat: false), .button(number: 0, isDown: true, clickCount: 1), .alive, .releaseAll] as [InputEvent] {
            tally.sent(InputPacket(sequence: 1, nanos: 0, event: event), at: 0)
            tally.played(1, at: 1)
        }
        XCTAssertEqual(tally.count, 0)
        XCTAssertEqual(tally.answers.count, 0)
    }

    // MARK: What the iMac played

    /// If macOS accelerates what is posted, the pointer goes further each time.
    func testPointerThatGoesFurther() {
        var fair = PlayedTally(), further = PlayedTally()
        for number in 1 ... 10 as ClosedRange<UInt32> {
            let time = move(number).nanos
            fair.played(move(number), drift: .zero, arrived: time, posted: time + 200_000)
            further.played(move(number), drift: CGVector(dx: 0.5, dy: 0), arrived: time, posted: time + (number == 5 ? 5_000_000 : 0))
        }
        XCTAssertEqual(fair.report.distanceError, 0, accuracy: 1e-9)
        XCTAssertEqual(fair.report.unevenness99, 0)
        XCTAssertEqual(fair.playing.seconds(share: 0.5) ?? 0, 0.0002, accuracy: 1e-9)
        XCTAssertEqual(fair.movementRate.perSecond ?? 0, 125, accuracy: 0.01)
        XCTAssertEqual(further.report.distanceError, 5, accuracy: 1e-9)
        XCTAssertEqual(further.report.unevenness99, 0.005, accuracy: 1e-9)
        fair.drifted(CGVector(dx: 0, dy: 7))
        XCTAssertEqual(fair.report.distanceError, 7, accuracy: 1e-9)
    }

    func testTheIMacKeepsNoKeysEither() {
        var tally = PlayedTally()
        tally.played(InputPacket(sequence: 1, nanos: 0, event: .key(usage: 0x070004, isDown: true, isRepeat: false)), drift: .zero, arrived: 0, posted: 0)
        XCTAssertEqual(tally.count, 0)
        XCTAssertEqual(tally.playing.count, 0)
    }

    // MARK: The guard

    func testAStoppedAppIsEnded() {
        var watch = HangWatch()
        XCTAssertFalse((0 ..< 100).contains { _ in watch.heardNothing() }, "it takes nothing yet")
        watch.heard(isHolding: true)
        for _ in 0 ..< HangWatch.patience - 1 { XCTAssertFalse(watch.heardNothing()) }
        watch.heard(isHolding: true)
        for _ in 0 ..< HangWatch.patience - 1 { XCTAssertFalse(watch.heardNothing()) }
        XCTAssertTrue(watch.heardNothing())
        watch.heard(isHolding: false)
        XCTAssertFalse((0 ..< 100).contains { _ in watch.heardNothing() })
    }
}
