import CableCore
import CoreGraphics
import XCTest

/// What the test on both Macs works out from its numbers.
final class InputTestRulesTests: XCTestCase {
    // MARK: Fine movement

    private func movement(deltas: (Int) -> Double, unaccelerated: (Int) -> Double) -> FineMovement {
        var m = FineMovement()
        // 0.3 points each, so the pointer travels 59.7 points after the first event.
        for step in 0 ..< 200 {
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
        for step in 0 ..< 120 {
            m.add(deltas: CGVector(dx: 1, dy: 0), unaccelerated: CGVector(dx: 0.4, dy: 0), location: CGPoint(x: step, y: 0))
        }
        XCTAssertNil(m.best)
        XCTAssertNil(FineMovement().best)
        XCTAssertEqual(m.findings.map(\.isFine), [false, false, true])
        XCTAssertEqual(m.findings.map(\.addsUp), [true, true, false])
    }

    /// A finger that goes to and fro ends where it began, so there every source has the right sum.
    private func toAndFro(scale: Double, points: Double, turns: Int) -> FineMovement {
        var m = FineMovement(), x = 0.0
        m.add(deltas: .zero, unaccelerated: .zero, location: CGPoint(x: 500, y: 400))
        for turn in 0 ..< turns {
            for _ in 0 ..< Int((points / 0.3).rounded()) {
                let way = turn % 2 == 0 ? 0.3 : -0.3
                x += way
                m.add(deltas: CGVector(dx: way * scale, dy: 0), unaccelerated: .zero, location: CGPoint(x: 500 + x, y: 400))
            }
        }
        return m
    }

    func testTheWrongScaleShowsAlsoToAndFro() {
        for (points, turns) in [(30.0, 4), (6, 20), (1.5, 80)] {
            XCTAssertEqual(toAndFro(scale: 1, points: points, turns: turns).best, .deltas)
            XCTAssertEqual(toAndFro(scale: 0.5, points: points, turns: turns).best, .location, "\(points) points")
            XCTAssertEqual(toAndFro(scale: 1.2, points: points, turns: turns).best, .location, "\(points) points")
        }
    }

    func testTooLittleMovementShowsNothing() {
        XCTAssertFalse(FineMovement().hasEnough)
        let short = toAndFro(scale: 1, points: 30, turns: 1), long = toAndFro(scale: 1, points: 30, turns: 2)
        XCTAssertFalse(short.hasEnough)
        XCTAssertNil(short.best)
        XCTAssertTrue(long.hasEnough)
        // Far, but in too few steps.
        var fast = FineMovement()
        for step in 0 ..< 50 {
            fast.add(deltas: CGVector(dx: 10.5, dy: 0), unaccelerated: .zero, location: CGPoint(x: Double(step) * 10.5, y: 0))
        }
        XCTAssertNil(fast.best)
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

    /// macOS moved the pointer by itself, which shows only at the next event, whatever that is.
    func testDriftAtAClickAndAScrollStepCounts() {
        func packet(_ number: UInt32, _ event: InputEvent) -> InputPacket { InputPacket(sequence: number, nanos: 0, event: event) }
        let click = InputEvent.button(number: 0, isDown: true, clickCount: 1), away = CGVector(dx: 50, dy: 0)
        let scroll = InputEvent.scroll(ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: 3, fixedX: 0, fixedY: 3, isContinuous: true,
                                                  phase: .changed, momentum: .none))
        var after = PlayedTally(), before = PlayedTally(), alone = PlayedTally()
        after.played(packet(1, .move(dx: 1, dy: 0)), drift: .zero, arrived: 0, posted: 0)
        for (number, event) in [(2, click), (3, scroll)] as [(UInt32, InputEvent)] {
            after.played(packet(number, event), drift: away, arrived: 0, posted: 0)
            before.played(packet(number, event), drift: away, arrived: 0, posted: 0)
            alone.played(packet(number, event), drift: away, arrived: 0, posted: 0)
        }
        before.played(packet(4, .move(dx: 1, dy: 0)), drift: .zero, arrived: 0, posted: 0)
        XCTAssertEqual(after.distanceError, 100, accuracy: 1e-9)
        XCTAssertEqual(before.distanceError, 100, accuracy: 1e-9)
        XCTAssertEqual(alone.distanceError, 100, accuracy: 1e-9)
    }

    // MARK: What the numbers say

    private let strokes = InputTestPart(name: "strokes", movements: 1000), flicks = InputTestPart(name: "flicks", scrolls: 400)
    private let video = InputTestPart(name: "video", isMeasured: false)

    private func sent(_ count: UInt32, answered: UInt32) -> SentTally {
        var tally = SentTally()
        for number in 1 ..< count + 1 { tally.sent(move(number), at: move(number).nanos) }
        for number in 1 ..< answered + 1 { tally.played(number, at: move(number).nanos + 1_000_000) }
        return tally
    }

    private func played(_ count: UInt32, late: UInt64 = 0) -> PlayedTally {
        var tally = PlayedTally()
        for number in 1 ..< count + 1 {
            tally.played(move(number), drift: .zero, arrived: 0, posted: move(number).nanos + (number % 2 == 0 ? late : 0))
        }
        return tally
    }

    private func marks(_ lines: [InputTestLine]) -> Set<InputTestLine.Mark> { Set(lines.map(\.mark)) }

    func testAPartPassesOnlyWithEnoughMovements() {
        XCTAssertEqual(marks(sent(1000, answered: 1000).lines(for: strokes)), [.note, .pass])
        XCTAssertEqual(marks(sent(999, answered: 999).lines(for: strokes)), [.note, .notTested])
        XCTAssertEqual(marks(played(1000).lines(for: strokes)), [.note, .pass])
        XCTAssertEqual(marks(played(999).lines(for: strokes)), [.note, .notTested])
        // One uneven step of a few would otherwise be 99 percent of them.
        XCTAssertEqual(marks(played(10, late: 9_000_000).lines(for: strokes)), [.note, .notTested])
        XCTAssertTrue(marks(played(1000, late: 9_000_000).lines(for: strokes)).contains(.fail))
    }

    func testAPartWithoutDataPassesNowhere() {
        for part in [strokes, flicks] {
            XCTAssertEqual(marks(SentTally().lines(for: part)), [.note, .notTested])
            XCTAssertEqual(marks(PlayedTally().lines(for: part)), [.note, .notTested])
        }
        XCTAssertEqual(marks(sent(5000, answered: 5000).lines(for: flicks)), [.note, .notTested], "movements are no scroll steps")
        XCTAssertEqual(marks(played(5000).lines(for: flicks)), [.note, .notTested])
    }

    /// 999 answers to 1000 packets are a loss. So a part has to be over before its numbers are read.
    func testALostPacketFails() {
        XCTAssertTrue(marks(sent(1000, answered: 999).lines(for: strokes)).contains(.fail))
        XCTAssertEqual(marks(sent(10, answered: 9).lines(for: strokes)), [.note, .notTested, .fail])
    }

    func testAPartThatIsNotMeasuredSaysNothing() {
        XCTAssertEqual(marks(sent(10, answered: 3).lines(for: video)), [.note])
        XCTAssertEqual(marks(played(3, late: 90_000_000).lines(for: video)), [.note])
    }

    func testOnlyAllPartsTogetherPass() {
        let pass = [InputTestLine(.note, ""), InputTestLine(.pass, "")]
        var result = InputTestResult(parts: 2)
        XCTAssertFalse(result.hasPassed)
        result.add(pass)
        XCTAssertFalse(result.hasPassed)
        XCTAssertEqual(result.text, "NOT TESTED: no FAIL, but only 1 of 2 parts are complete")
        result.add(pass)
        XCTAssertTrue(result.hasPassed)
        XCTAssertEqual(result.text, "PASS")
        var more = result
        more.add(pass)
        XCTAssertFalse(more.hasPassed, "a part began twice, so nobody knows which is which")
        for (mark, start) in [(InputTestLine.Mark.fail, "FAIL"), (.notTested, "NOT TESTED")] {
            var other = InputTestResult(parts: 1)
            other.add(pass + [InputTestLine(mark, "")])
            XCTAssertFalse(other.hasPassed)
            XCTAssertTrue(other.text.hasPrefix(start))
            var outside = result
            outside.note(mark)
            XCTAssertFalse(outside.hasPassed)
            XCTAssertTrue(outside.text.hasPrefix(start))
        }
    }

    func testThePartsAskForData() {
        XCTAssertEqual(InputTestPart.all.count, 5)
        XCTAssertTrue(InputTestPart.all.allSatisfy { !$0.isMeasured || $0.movements >= 1000 || $0.scrolls >= 100 })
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
