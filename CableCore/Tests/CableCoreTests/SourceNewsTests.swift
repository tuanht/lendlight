import CableCore
import XCTest

final class SourceNewsTests: XCTestCase {
    private var news = SourceNews()
    private var now = 100.0

    override func setUp() {
        news = SourceNews()
        now = 100
    }

    private func source(_ level: Double, byKey: Bool = false) -> BrightnessMessage { .source(level: level, byKey: byKey) }

    /// Reads the screen, and returns what goes out.
    private func read(_ level: Double?, isLidClosed: Bool = false) -> [BrightnessMessage] {
        news.read(level: level, isLidClosed: isLidClosed, at: now)
        return news.messages(at: now)
    }

    /// Connected and following, with 0.5 sent, and the next one allowed at once.
    private func follow() {
        news.connected()
        news.follow(true)
        XCTAssertEqual(read(0.5), [source(0.5)])
        now += 1
    }

    // MARK: Not following

    func testWithoutFollowingOnlyNoSourceOnce() {
        news.connected()
        XCTAssertFalse(news.isWatching)
        XCTAssertEqual(news.messages(at: now), [.noSource])
        XCTAssertEqual(read(0.5), [])
        XCTAssertNil(news.nextTime(after: now))
        now += 100
        XCTAssertEqual(read(0.8), [])
    }

    func testNothingWithoutAConnection() {
        news.follow(true)
        XCTAssertFalse(news.isWatching)
        XCTAssertEqual(read(0.5), [])
        news.connected()
        XCTAssertTrue(news.isWatching)
        XCTAssertEqual(read(0.5), [source(0.5)])
        news.disconnected()
        XCTAssertEqual(read(0.6), [])
        news.connected()
        XCTAssertEqual(read(0.6), [source(0.6)])
    }

    func testSwitchingOnAndOff() {
        news.connected()
        XCTAssertEqual(news.messages(at: now), [.noSource])
        news.follow(true)
        XCTAssertEqual(news.messages(at: now), [], "no level is known yet")
        XCTAssertEqual(read(0.5), [source(0.5)])
        news.follow(false)
        XCTAssertEqual(news.messages(at: now), [.noSource])
    }

    // MARK: Levels

    func testOnlyChangesAreSent() {
        follow()
        XCTAssertEqual(read(0.5), [])
        XCTAssertEqual(read(0.5002), [])
        XCTAssertEqual(read(0.55), [source(0.55)])
    }

    /// Changes smaller than that must not get lost for good.
    func testSmallChangesAddUp() {
        follow()
        var sent: [BrightnessMessage] = []
        for step in 1 ... 20 {
            now += 1
            sent += read(0.5 + Double(step) * 0.0004)
        }
        XCTAssertGreaterThan(sent.count, 3)
    }

    func testAtMostTwentyASecondAndTheNewestWins() {
        follow()
        var sent: [BrightnessMessage] = []
        for step in 0 ... 200 {
            sent += read(0.5 + Double(step + 1) * 0.002)
            now += 0.005
        }
        XCTAssertLessThanOrEqual(sent.count, 21)
        XCTAssertGreaterThanOrEqual(sent.count, 18)
        while let next = news.nextTime(after: now), next < now + 1 {
            now = next
            sent += news.messages(at: now)
        }
        guard case .source(let last, _)? = sent.last else { return XCTFail() }
        XCTAssertEqual(last, 0.902, accuracy: 0.0001)
    }

    // MARK: Keys on the MacBook

    func testAChangeWithinASecondOfAKeyIsByKey() {
        follow()
        news.keyPressed(at: now)
        XCTAssertEqual(read(0.56), [source(0.56, byKey: true)])
        now += 0.9
        XCTAssertEqual(read(0.6), [source(0.6, byKey: true)])
        now += 0.2
        XCTAssertEqual(read(0.65), [source(0.65)])
    }

    /// Without messages of macOS, the check once a second could come too late to tell.
    func testLooksOftenAfterAKey() {
        follow()
        XCTAssertNil(news.nextTime(after: now))
        news.keyPressed(at: now)
        XCTAssertEqual(news.nextTime(after: now)!, now + 0.1, accuracy: 0.001)
        now += 1.1
        XCTAssertNil(news.nextTime(after: now))
    }

    func testAKeyIsNotForgottenWhileALevelWaits() {
        follow()
        XCTAssertEqual(read(0.51), [source(0.51)])
        news.keyPressed(at: now)
        now += 0.01
        XCTAssertEqual(read(0.57), [])
        now += 0.05
        XCTAssertEqual(read(0.57), [source(0.57, byKey: true)])
    }

    // MARK: The lid

    func testClosedLidGivesNoSourceAtOnce() {
        follow()
        XCTAssertEqual(read(0.5, isLidClosed: true), [.noSource])
        XCTAssertEqual(read(nil, isLidClosed: true), [])
        now += 5
        XCTAssertEqual(read(0.4), [source(0.4)])
    }

    /// The level can fall to 0 before macOS says that the lid is closed.
    func testLevelNearZeroIsHeldForASecond() {
        follow()
        XCTAssertEqual(read(0), [])
        XCTAssertEqual(news.nextTime(after: now), now + 1)
        now += 0.5
        XCTAssertEqual(read(0.01), [])
        XCTAssertEqual(read(0.01, isLidClosed: true), [.noSource])
    }

    func testLevelNearZeroThatStaysIsSent() {
        follow()
        news.keyPressed(at: now)
        XCTAssertEqual(read(0), [])
        now += 0.5
        XCTAssertEqual(read(0), [])
        now += 0.5
        XCTAssertEqual(read(0), [source(0, byKey: true)])
        now += 0.1
        XCTAssertEqual(read(0.01), [source(0.01, byKey: false)], "not held again")
    }

    func testLevelThatComesBackFromZeroIsNotHeld() {
        follow()
        XCTAssertEqual(read(0), [])
        now += 0.5
        XCTAssertEqual(read(0.5), [])
        now += 0.6
        XCTAssertEqual(read(0), [], "a new second")
    }

    /// macOS drops the screen for a moment when screens change or go to sleep.
    func testMissingScreenCountsAfterASecond() {
        follow()
        XCTAssertEqual(read(nil), [])
        XCTAssertEqual(news.nextTime(after: now), now + 1)
        now += 0.5
        XCTAssertEqual(read(0.5), [])
        XCTAssertEqual(read(nil), [])
        now += 1
        XCTAssertEqual(read(nil), [.noSource])
        XCTAssertNil(news.nextTime(after: now))
        now += 1
        XCTAssertEqual(read(nil), [])
        XCTAssertNil(news.nextTime(after: now))
    }

    // MARK: Sleep

    func testNothingWhileAsleepAndTheStateAfterwards() {
        follow()
        news.slept()
        XCTAssertFalse(news.isWatching)
        XCTAssertEqual(read(0), [])
        now += 100
        XCTAssertEqual(read(nil), [])
        XCTAssertNil(news.nextTime(after: now))
        news.woke()
        XCTAssertEqual(read(0.5), [source(0.5)])

        news.follow(false)
        XCTAssertEqual(news.messages(at: now), [.noSource])
        news.slept()
        XCTAssertEqual(news.messages(at: now), [])
        news.woke()
        XCTAssertEqual(news.messages(at: now), [.noSource])
    }

    // MARK: Follow Again

    // MARK: The pause

    /// The iMac leaves its own pause only for a `noSource` and a new `source`.
    func testFollowAgain() {
        follow()
        news.pause(true)
        XCTAssertFalse(news.isWatching)
        XCTAssertEqual(read(0.5), [.noSource])
        XCTAssertEqual(read(0.6), [])
        news.pause(false)
        XCTAssertEqual(news.messages(at: now), [], "the level may be another one by now")
        XCTAssertEqual(read(0.5), [source(0.5)])
        XCTAssertEqual(read(0.5), [])
    }

    func testNoSourceDuringAPause() {
        follow()
        news.pause(true)
        XCTAssertEqual(read(0.5), [.noSource])
        // The lid.
        XCTAssertEqual(read(nil, isLidClosed: true), [])
        XCTAssertEqual(read(0.5), [])
        news.slept()
        news.woke()
        now += 5
        XCTAssertEqual(read(0.6), [.noSource])
        // The display off and on, or another connection.
        news.disconnected()
        news.connected()
        now += 5
        XCTAssertEqual(read(0.7), [.noSource])
        XCTAssertEqual(read(0.8), [])
        XCTAssertNil(news.nextTime(after: now))
        news.pause(false)
        XCTAssertEqual(read(0.8), [source(0.8)])
    }

    func testEveryLevelIsValid() {
        follow()
        for level in [0.3, 1, 0.02] {
            for message in read(level) { XCTAssertEqual(try? BrightnessMessage(decoding: message.encoded()), message) }
            now += 1
        }
    }
}
