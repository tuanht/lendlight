import XCTest
import CableCore

/// Refreshes every 16 ms. A planned draw comes 5 ms before one, and 2 ms are just enough. All times in milliseconds.
private struct Clock {
    var schedule = DrawSchedule(interval: 16_000_000, lead: 5_000_000, shortestLead: 2_000_000)

    func timeToDraw(at now: UInt64) -> UInt64 { schedule.timeToDraw(at: now * 1_000_000) / 1_000_000 }
    mutating func drawn(at now: UInt64) { schedule.drawn(at: now * 1_000_000) }
    mutating func shown(at refresh: UInt64, drawnAt: UInt64) {
        schedule.shown(at: refresh * 1_000_000, drawnAt: drawnAt * 1_000_000)
    }

    /// One draw at 990 that appeared at 1000.
    static func running() -> Clock {
        var clock = Clock()
        clock.drawn(at: 990)
        clock.shown(at: 1000, drawnAt: 990)
        return clock
    }

    /// A draw at 1002 for 1016, and from 1010 on every 16 ms one that waits behind the one before.
    /// The next frame arrives 6 ms before the refresh `taken`, which the last of these draws takes.
    static func behind(_ count: Int) -> (clock: Clock, now: UInt64, taken: UInt64) {
        var clock = running(), last: UInt64 = 1002, refresh: UInt64 = 1016
        clock.drawn(at: last)
        for i in 0 ..< UInt64(count) {
            let now = 1010 + i * 16
            XCTAssertEqual(clock.timeToDraw(at: now), now, "draw \(i)")
            clock.drawn(at: now)
            clock.shown(at: refresh, drawnAt: last)
            last = now
            refresh += 16
        }
        return (clock, refresh - 6, refresh)
    }
}

final class DrawScheduleTests: XCTestCase {
    func testDrawsAtOnceWhileNothingIsKnown() {
        var clock = Clock()
        XCTAssertEqual(clock.timeToDraw(at: 1000), 1000)
        for i in 0 ..< 20 { clock.drawn(at: 1000 + UInt64(i)) }
        XCTAssertEqual(clock.timeToDraw(at: 1020), 1020)
    }

    func testDrawsAtOnceWhenTheNextRefreshIsFree() {
        var clock = Clock.running()
        for i in 0 ..< 20 as Range<UInt64> {
            let now = 1001 + i * 16
            XCTAssertEqual(clock.timeToDraw(at: now), now)
            clock.drawn(at: now)
            clock.shown(at: now + 15, drawnAt: now)
        }
    }

    func testDrawsThatKeepWaitingEndWithAPlannedOne() {
        var (clock, now, taken) = Clock.behind(DrawSchedule.patience)
        let planned = clock.timeToDraw(at: now)
        XCTAssertEqual(planned, taken + 16 - 5)
        XCTAssertEqual(clock.timeToDraw(at: now + 2), planned, "a frame until then gets the same time")
        clock.shown(at: taken, drawnAt: now - 16)
        clock.drawn(at: planned)                        // for taken + 16
        now = taken + 17
        XCTAssertEqual(clock.timeToDraw(at: now), now, "in time again")
        clock.drawn(at: now)
        XCTAssertEqual(clock.timeToDraw(at: now + 1), now + 1, "and waiting is allowed again")
    }

    func testAFrameInTimeEndsTheRow() {
        var (clock, now, taken) = Clock.behind(DrawSchedule.patience - 1)
        clock.shown(at: taken, drawnAt: now - 16)
        clock.drawn(at: taken + 1)                      // came late, so the refresh after is free for it
        now = taken + 10
        XCTAssertEqual(clock.timeToDraw(at: now), now)
        clock.drawn(at: now)
        XCTAssertEqual(clock.timeToDraw(at: now + 16), now + 16)
    }

    /// The first one appears at 1016, the second one at 1032.
    func testNeverTwoInARowBeforeANewOne() {
        var clock = Clock.running()
        clock.drawn(at: 1002)
        clock.drawn(at: 1004)
        XCTAssertEqual(clock.timeToDraw(at: 1006), 1043, "5 ms before 1048")
    }

    /// Where a draw appears counts more than where it was expected.
    func testALateDrawDelaysTheNextOne() {
        var clock = Clock.running()
        clock.drawn(at: 1002)                           // for 1016, but shown at 1032
        clock.drawn(at: 1025)                           // for 1032, so now for 1048
        clock.shown(at: 1032, drawnAt: 1002)
        clock.drawn(at: 1033)                           // for 1064
        XCTAssertEqual(clock.timeToDraw(at: 1034), 1075)
    }

    func testAnUnreportedDrawIsForgotten() {
        var clock = Clock.running()
        clock.drawn(at: 1002)
        clock.drawn(at: 1003)
        clock.drawn(at: 1004)
        clock.shown(at: 1032, drawnAt: 1004)
        clock.drawn(at: 1033)                           // for 1048
        XCTAssertEqual(clock.timeToDraw(at: 1034), 1034)
    }

    /// Whether the refresh is free or taken: 1014.5 is too close to 1016, and 1013.5 is not.
    func testNeverDrawsRightBeforeARefresh() {
        for isTaken in [false, true] {
            var clock = Clock.running()
            if isTaken { clock.drawn(at: 1002) }
            XCTAssertEqual(clock.schedule.timeToDraw(at: 1_013_500_000), 1_013_500_000)
            XCTAssertEqual(clock.schedule.timeToDraw(at: 1_014_500_000), 1_016_500_000)
            XCTAssertEqual(clock.schedule.timeToDraw(at: 1_015_900_000), 1_016_500_000)
            XCTAssertEqual(clock.schedule.timeToDraw(at: 1_016_100_000), 1_016_100_000)
            XCTAssertEqual(clock.schedule.timeToDraw(at: 1_030_500_000), 1_032_500_000, "one refresh later")
        }
    }

    /// The refreshes are counted from the last known one, which is too inexact after a while.
    func testForgetsTheRefreshesAfterAPause() {
        var clock = Clock.running()
        for i in 0 ..< 20 as Range<UInt64> { clock.drawn(at: 1500 + i) }
        XCTAssertEqual(clock.timeToDraw(at: 1520), 1520)
    }
}
