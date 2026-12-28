import CableCore
import CoreGraphics
import XCTest

/// What the test on both Macs works out from its numbers.
final class InputTestRulesTests: XCTestCase {
    // MARK: Fine movement

    private struct FixedNumbers: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 29)
        }
    }

    private enum Place: CaseIterable { case exact, halves, rounded, floored }

    /// A finger that goes to and fro for `seconds` at 120 events a second, 1.5 seconds each way, and shakes a little. The delta
    /// fields and the fields 170 and 171 hold its way times these scales. Without the first one, the deltas are whole points
    /// that catch up.
    private func finger(_ speed: Double, seconds: Int = 10, diagonal: Bool = false, place: Place = .exact, deltas: Double? = 1,
                        unaccelerated: Double = 0.6, seed: UInt64 = 1) -> FineMovement {
        func shown(_ value: Double) -> Double {
            switch place {
            case .exact: value
            case .halves: (value * 2).rounded() / 2
            case .rounded: value.rounded()
            case .floored: value.rounded(.down)
            }
        }
        var numbers = FixedNumbers(state: seed), movement = FineMovement()
        var x = 500.3, y = 400.7, whole = CGPoint(x: 500, y: 401)
        for event in 0 ..< seconds * 120 {
            let step = speed / 120, turn = event / 180 % 2 == 0 ? 1.0 : -1
            let dx = turn * step * Double.random(in: 0.5 ... 1.5, using: &numbers)
            let dy = (diagonal ? turn * step * 0.6 : 0) + step * Double.random(in: -0.15 ... 0.15, using: &numbers)
            x += dx
            y += dy
            let next = CGPoint(x: x.rounded(), y: y.rounded())
            defer { whole = next }
            movement.add(deltas: deltas.map { CGVector(dx: dx * $0, dy: dy * $0) } ?? CGVector(dx: next.x - whole.x, dy: next.y - whole.y),
                         unaccelerated: CGVector(dx: dx * unaccelerated, dy: dy * unaccelerated),
                         location: CGPoint(x: shown(x), y: shown(y)))
        }
        return movement
    }

    /// 4 points a second need more time than the others.
    private static let speeds = [(4.0, 30), (10, 10), (25, 10), (60, 10)]

    private func forEachFinger(_ check: (_ speed: Double, _ seconds: Int, _ diagonal: Bool, _ place: Place, _ seed: UInt64, _ name: String) -> Void) {
        for (speed, seconds) in Self.speeds {
            for diagonal in [false, true] {
                for place in Place.allCases {
                    for seed in 1 ... 4 as ClosedRange<UInt64> {
                        check(speed, seconds, diagonal, place, seed, "\(speed) points/s, diagonal \(diagonal), \(place), seed \(seed)")
                    }
                }
            }
        }
    }

    /// macOS may report the pointer's place in whole points although the deltas are right.
    func testRightDeltasAreTakenHoweverThePlaceIsRounded() {
        forEachFinger { speed, seconds, diagonal, place, seed, name in
            let m = finger(speed, seconds: seconds, diagonal: diagonal, place: place, seed: seed)
            XCTAssertTrue(m.hasEnough, name)
            XCTAssertEqual(m.best, .deltas, name)
        }
    }

    /// The sum alone would be right in the end, because the finger goes to and fro.
    func testTheWrongScaleIsNeverTaken() {
        forEachFinger { speed, seconds, diagonal, place, seed, name in
            for scale in [0.5, 2] {
                let m = finger(speed, seconds: seconds, diagonal: diagonal, place: place, deltas: scale, unaccelerated: scale, seed: seed)
                XCTAssertNil(m.best, "scale \(scale), \(name)")
            }
        }
    }

    func testFields170And171WhenTheDeltasAreWhole() {
        forEachFinger { speed, seconds, diagonal, place, seed, name in
            let m = finger(speed, seconds: seconds, diagonal: diagonal, place: place, deltas: nil, unaccelerated: 1, seed: seed)
            XCTAssertEqual(m.best, .unaccelerated, name)
            XCTAssertFalse(m.isOnlyPlaceFine, name)
        }
    }

    /// The place stands still while the pointer is frozen, so it is never an answer, however fine it is.
    func testThePlaceIsNeverTaken() {
        let fine = finger(25, deltas: nil), whole = finger(25, place: .rounded, deltas: nil)
        XCTAssertNil(fine.best)
        XCTAssertTrue(fine.isOnlyPlaceFine)
        XCTAssertNil(whole.best)
        XCTAssertFalse(whole.isOnlyPlaceFine)
        XCTAssertFalse(finger(25).isOnlyPlaceFine)
        XCTAssertEqual(fine.findings.map(\.isFine), [false, true, true])
    }

    func testShortStrokes() {
        // 1.5 seconds each way, so 6 points.
        for place in Place.allCases {
            XCTAssertEqual(finger(4, seconds: 40, place: place).best, .deltas, "\(place)")
            XCTAssertNil(finger(4, seconds: 40, place: place, deltas: 0.5).best, "\(place)")
        }
    }

    func testTooLittleMovementShowsNothing() {
        XCTAssertFalse(FineMovement().hasEnough)
        XCTAssertFalse(finger(4).hasEnough, "40 points")
        XCTAssertNil(finger(4).best)
        XCTAssertFalse(finger(4).isOnlyPlaceFine)
        XCTAssertFalse(finger(0.5, seconds: 200).hasEnough, "it only shakes, and no stroke can be told from that")
        // Far, but in too few steps.
        var fast = FineMovement()
        for step in 0 ..< 50 {
            fast.add(deltas: CGVector(dx: 10.5, dy: 0), unaccelerated: .zero, location: CGPoint(x: Double(step) * 10.5, y: 0))
        }
        XCTAssertFalse(fast.hasEnough)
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
