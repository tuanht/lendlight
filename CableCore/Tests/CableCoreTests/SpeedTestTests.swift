import CableCore
import XCTest

final class SpeedTestTests: XCTestCase {
    /// Answers every message, the first at `start` and then one every `step`.
    private func answerAll(_ test: inout SpeedTest, sent: Int, from start: TimeInterval, every step: TimeInterval) throws {
        var waiting = sent, time = start
        while waiting > 0 {
            let next = try test.answered(at: time)
            waiting += next - 1
            time += step
        }
    }

    func testNormalTest() throws {
        var test = SpeedTest()
        XCTAssertEqual(test.speed, .measuring)
        XCTAssertTrue(test.isHolding)
        XCTAssertEqual(test.heard(knowsTest: true, at: 0), 8)

        XCTAssertEqual(try test.answered(at: 0.1), 1)
        XCTAssertEqual(try test.answered(at: 0.299), 1)
        XCTAssertEqual(try test.answered(at: 0.3), 0)
        for _ in 0 ..< 6 { XCTAssertEqual(try test.answered(at: 0.4), 0) }
        XCTAssertTrue(test.isHolding)
        XCTAssertEqual(test.speed, .measuring)

        XCTAssertEqual(try test.answered(at: 0.5), 0)
        XCTAssertFalse(test.isHolding)
    }

    func testTimeCountsFromTheStartOfTheTest() throws {
        var test = SpeedTest()
        XCTAssertEqual(test.heard(knowsTest: true, at: 100), 8)
        XCTAssertEqual(try test.answered(at: 100.2), 1)
        XCTAssertEqual(try test.answered(at: 100.31), 0)
    }

    func testSpeedLeavesOutTheStart() throws {
        var test = SpeedTest()
        let sent = test.heard(knowsTest: true, at: 0)
        try answerAll(&test, sent: sent, from: 0.1, every: 0.001)
        XCTAssertFalse(test.isHolding)
        guard case .measured(let bitsPerSecond) = test.speed else { return XCTFail("\(test.speed)") }
        XCTAssertEqual(bitsPerSecond, 8.388608e9, accuracy: 1e6)
    }

    func testNoTimeBetweenTheAnswersIsUnknown() throws {
        var test = SpeedTest()
        let sent = test.heard(knowsTest: true, at: 0)
        try answerAll(&test, sent: sent, from: 0.4, every: 0)
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertFalse(test.isHolding)
    }

    func testAnswersTooCloseTogetherAreUnknown() throws {
        var test = SpeedTest()
        _ = test.heard(knowsTest: true, at: 0)
        _ = try test.answered(at: 0.1)
        _ = try test.answered(at: 0.10002)
        test.limitReached()
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertEqual(test.answers, 2)
        XCTAssertFalse(test.isHolding)
    }

    func testShortestTimeStillGivesASpeed() throws {
        var test = SpeedTest()
        _ = test.heard(knowsTest: true, at: 0)
        _ = try test.answered(at: 0)
        _ = try test.answered(at: 0.05)
        test.limitReached()
        guard case .measured(let bitsPerSecond) = test.speed else { return XCTFail("\(test.speed)") }
        XCTAssertEqual(bitsPerSecond, 167_772_160, accuracy: 1)
    }

    func testOlderApp() {
        var test = SpeedTest()
        XCTAssertEqual(test.heard(knowsTest: false, at: 0), 0)
        XCTAssertEqual(test.speed, .outdated)
        XCTAssertFalse(test.isHolding)
    }

    func testNewerAppAfterAnOlderOne() {
        var test = SpeedTest()
        _ = test.heard(knowsTest: false, at: 0)
        XCTAssertEqual(test.heard(knowsTest: true, at: 1), 0)
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertFalse(test.isHolding)
    }

    func testLateFeatures() {
        var test = SpeedTest()
        test.featuresAreLate()
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertFalse(test.isHolding)
        XCTAssertEqual(test.heard(knowsTest: true, at: 0.3), 0)
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertFalse(test.isHolding)
        XCTAssertEqual(test.heard(knowsTest: false, at: 0.4), 0)
        XCTAssertEqual(test.speed, .outdated)
        XCTAssertFalse(test.isHolding)
    }

    func testFeaturesTwice() throws {
        var test = SpeedTest()
        let sent = test.heard(knowsTest: true, at: 0)
        XCTAssertEqual(test.heard(knowsTest: true, at: 0.1), 0)
        XCTAssertEqual(test.speed, .measuring)
        XCTAssertTrue(test.isHolding)
        // The time still counts from the first call.
        XCTAssertEqual(try test.answered(at: 0.35), 0)
        try answerAll(&test, sent: sent - 1, from: 0.36, every: 0.01)
        let speed = test.speed
        XCTAssertEqual(test.heard(knowsTest: true, at: 1), 0)
        XCTAssertEqual(test.speed, speed)
        XCTAssertFalse(test.isHolding)
    }

    func testOlderAppDuringOrAfterTheTestChangesNothing() throws {
        var test = SpeedTest()
        let sent = test.heard(knowsTest: true, at: 0)
        XCTAssertEqual(test.heard(knowsTest: false, at: 0.1), 0)
        XCTAssertEqual(test.speed, .measuring)
        XCTAssertTrue(test.isHolding)
        try answerAll(&test, sent: sent, from: 0.4, every: 0.01)
        let speed = test.speed
        XCTAssertEqual(test.heard(knowsTest: false, at: 1), 0)
        XCTAssertEqual(test.speed, speed)
        XCTAssertFalse(test.isHolding)
    }

    func testFeaturesAreLateDuringTheTestChangesNothing() throws {
        var test = SpeedTest()
        _ = test.heard(knowsTest: true, at: 0)
        test.featuresAreLate()
        XCTAssertEqual(test.speed, .measuring)
        XCTAssertTrue(test.isHolding)
        XCTAssertEqual(try test.answered(at: 0.1), 1)
    }

    func testStall() {
        var test = SpeedTest()
        XCTAssertEqual(test.heard(knowsTest: true, at: 0), 8)
        test.limitReached()
        XCTAssertEqual(test.speed, .unknown)
        XCTAssertFalse(test.isHolding)
    }

    func testSlowCable() throws {
        var test = SpeedTest()
        _ = test.heard(knowsTest: true, at: 0)
        for time in [0.2, 0.4, 0.6] { _ = try test.answered(at: time) }
        test.limitReached()
        XCTAssertFalse(test.isHolding)
        guard case .measured(let bitsPerSecond) = test.speed else { return XCTFail("\(test.speed)") }
        let bytes: Int = 2 * 1_048_576
        let bits = Double(bytes * 8)
        let expected: Double = bits / 0.4
        XCTAssertEqual(bitsPerSecond, expected, accuracy: 1)

        let speed = test.speed
        // The first answer refilled, so 9 messages were asked for and 6 are still unanswered.
        for _ in 0 ..< 6 { XCTAssertEqual(try test.answered(at: 1.5), 0) }
        XCTAssertEqual(test.speed, speed)
        XCTAssertThrowsError(try test.answered(at: 1.6))
    }

    func testLimitWithoutARunningTestChangesNothing() throws {
        var test = SpeedTest()
        test.limitReached()
        XCTAssertEqual(test.speed, .measuring)
        XCTAssertTrue(test.isHolding)

        let sent = test.heard(knowsTest: true, at: 0)
        try answerAll(&test, sent: sent, from: 0.4, every: 0.01)
        let speed = test.speed
        test.limitReached()
        XCTAssertEqual(test.speed, speed)

        var older = SpeedTest()
        _ = older.heard(knowsTest: false, at: 0)
        older.limitReached()
        XCTAssertEqual(older.speed, .outdated)
    }

    func testAnswerWithoutAMessageThrows() throws {
        var test = SpeedTest()
        XCTAssertThrowsError(try test.answered(at: 0))

        let sent = test.heard(knowsTest: true, at: 0)
        try answerAll(&test, sent: sent, from: 0.4, every: 0.001)
        XCTAssertThrowsError(try test.answered(at: 0.5))
    }

    func testReportOfANormalTest() throws {
        var test = SpeedTest()
        XCTAssertNil(test.report)
        _ = test.heard(knowsTest: true, at: 10)
        XCTAssertNil(test.report)
        for time in [10.002, 10.102, 10.302] { _ = try test.answered(at: time) }
        XCTAssertNil(test.report)
        test.limitReached()
        // 2 MiB in 0.3 s.
        XCTAssertEqual(test.report, "speed test: 0.1 Gbit/s, 3 answers in 300.0 ms, first after 2.0 ms, longest wait 200.0 ms")
    }

    func testReportWithoutASpeed() throws {
        var silent = SpeedTest()
        _ = silent.heard(knowsTest: true, at: 0)
        silent.limitReached()
        XCTAssertEqual(silent.report, "speed test: no result, 0 answers")

        var close = SpeedTest()
        _ = close.heard(knowsTest: true, at: 0)
        for time in [0.1, 0.101] { _ = try close.answered(at: time) }
        close.limitReached()
        XCTAssertEqual(close.report, "speed test: no result, 2 answers in 1.0 ms, first after 100.0 ms, longest wait 1.0 ms")
    }

    func testReportWithoutATest() {
        var late = SpeedTest()
        late.featuresAreLate()
        XCTAssertEqual(late.report, "speed test: skipped, the iMac didn't say in time whether it knows the test")

        var older = SpeedTest()
        _ = older.heard(knowsTest: false, at: 0)
        XCTAssertEqual(older.report, "speed test: skipped, the iMac's app is too old")
    }
}
