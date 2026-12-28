import CableCore
import XCTest

final class FullScreenOrderTests: XCTestCase {
    private var order = FullScreenOrder()

    private func handle(_ event: FullScreenOrder.Event, canMove: Bool = true, at time: TimeInterval) -> FullScreenOrder.Action? {
        order.handle(event, canMove: canMove, at: time)
    }

    private func tick(isFullScreen: Bool = false, canMove: Bool = true, at time: TimeInterval) -> FullScreenOrder.Action? {
        handle(.tick(isFullScreen: isFullScreen), canMove: canMove, at: time)
    }

    private func enter() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(handle(.entered, at: 1))
    }

    func testPictureComesAndGoes() {
        XCTAssertFalse(order.isInUse)
        enter()
        XCTAssertTrue(order.isInUse)
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(handle(.hide, at: 10), .close)
        // Until macOS is done.
        XCTAssertTrue(order.isInUse)
        XCTAssertNil(handle(.left, at: 10.2))
        XCTAssertFalse(order.isInUse)
        XCTAssertFalse(order.isWaiting)
    }

    func testEndWhileEnteringWaitsForTheTransition() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(handle(.hide, at: 0.3))
        XCTAssertNil(tick(at: 0.5))
        XCTAssertEqual(handle(.entered, at: 1), .close)
        XCTAssertNil(handle(.left, at: 1.2))
        XCTAssertFalse(order.isInUse)
    }

    func testLastWishWinsWhileEntering() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(handle(.hide, at: 0.3))
        XCTAssertNil(handle(.show, at: 0.4))
        XCTAssertNil(handle(.entered, at: 1))
    }

    func testNewPictureWhileLeavingEntersAfterwards() {
        enter()
        XCTAssertEqual(handle(.hide, at: 10), .close)
        XCTAssertNil(handle(.show, at: 10.1))
        XCTAssertNil(handle(.left, at: 10.2))
        // macOS still moves to the desktop.
        XCTAssertNil(tick(at: 10.7))
        XCTAssertTrue(order.isWaiting)
        XCTAssertEqual(tick(at: 11.2), .enter)
    }

    func testLastWishWinsWhileLeaving() {
        enter()
        XCTAssertEqual(handle(.hide, at: 10), .close)
        XCTAssertNil(handle(.show, at: 10.1))
        XCTAssertNil(handle(.hide, at: 10.15))
        XCTAssertNil(handle(.left, at: 10.2))
        XCTAssertNil(tick(at: 20))
        XCTAssertFalse(order.isInUse)
    }

    func testFailureIsTriedAgainThreeTimesAndThenCoversTheDesktop() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertEqual(handle(.failed, at: 1), .close)
        XCTAssertNil(tick(at: 1.5))
        XCTAssertEqual(tick(at: 2), .enter)
        XCTAssertEqual(handle(.failed, at: 3), .close)
        XCTAssertEqual(tick(at: 4), .enter)
        XCTAssertEqual(handle(.failed, at: 5), .close)
        XCTAssertEqual(tick(at: 6), .cover)
        XCTAssertFalse(order.isWaiting)
        XCTAssertNil(tick(at: 60))
        XCTAssertEqual(handle(.hide, at: 61), .close)
        XCTAssertFalse(order.isInUse)
        // The next picture gets its tries again.
        XCTAssertNil(handle(.show, at: 61.5))
        XCTAssertEqual(tick(at: 62), .enter)
    }

    func testFailureAfterTheEndIsNotTriedAgain() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(handle(.hide, at: 0.5))
        XCTAssertEqual(handle(.failed, at: 1), .close)
        XCTAssertFalse(order.isInUse)
        XCTAssertNil(tick(at: 5))
    }

    func testLeavingByHandTellsTheMac() {
        enter()
        XCTAssertEqual(handle(.leaving, at: 10), .tellMac)
        // The Mac's picture ends a moment later.
        XCTAssertNil(handle(.hide, at: 10.1))
        XCTAssertNil(handle(.left, at: 11))
        XCTAssertFalse(order.isInUse)
    }

    func testLeavingOnOrderTellsNobody() {
        enter()
        XCTAssertEqual(handle(.hide, at: 10), .close)
        XCTAssertNil(handle(.leaving, at: 10))
    }

    func testWaitsForTheUnlockToEnterButNotToLeave() {
        XCTAssertNil(handle(.show, canMove: false, at: 0))
        XCTAssertTrue(order.isWaiting)
        XCTAssertNil(tick(canMove: false, at: 100))
        XCTAssertEqual(tick(at: 101), .enter)
        XCTAssertNil(handle(.entered, at: 102))
        XCTAssertEqual(handle(.hide, canMove: false, at: 200), .close)
        XCTAssertNil(handle(.left, canMove: false, at: 200.2))
        XCTAssertFalse(order.isInUse)
    }

    func testEndWhileLockedNeedsNothing() {
        XCTAssertNil(handle(.show, canMove: false, at: 0))
        XCTAssertNil(handle(.hide, canMove: false, at: 1))
        XCTAssertFalse(order.isInUse)
        XCTAssertNil(tick(at: 2))
    }

    func testMissingAnswerIsLookedUp() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(tick(at: 4.9))
        XCTAssertNil(tick(isFullScreen: true, at: 5))
        XCTAssertFalse(order.isWaiting)
        XCTAssertEqual(handle(.hide, at: 10), .close)
        XCTAssertNil(tick(isFullScreen: true, at: 15))
        XCTAssertFalse(order.isInUse)
    }

    func testMissingAnswerOutsideFullScreenIsAFailure() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertEqual(tick(at: 5), .close)
        XCTAssertEqual(tick(at: 6), .enter)
    }

    func testLockWhileEnteringIsNoFailure() {
        XCTAssertEqual(handle(.show, at: 0), .enter)
        XCTAssertNil(tick(canMove: false, at: 1))
        XCTAssertNil(tick(canMove: false, at: 600))
        XCTAssertNil(tick(at: 601))
        XCTAssertNil(handle(.entered, at: 602))
        XCTAssertFalse(order.isWaiting)
    }

    func testNewPictureAfterLeavingByHand() {
        enter()
        XCTAssertEqual(handle(.leaving, at: 10), .tellMac)
        XCTAssertNil(handle(.hide, at: 10.1))
        XCTAssertNil(handle(.show, at: 10.5))
        XCTAssertNil(handle(.left, at: 11))
        XCTAssertNil(tick(at: 11.5))
        XCTAssertEqual(tick(at: 12), .enter)
        XCTAssertNil(handle(.entered, at: 13))
        XCTAssertFalse(order.isWaiting)
    }

    func testLateAnswersAfterGivingUpChangeNothing() {
        for late in [FullScreenOrder.Event.entered, .failed, .leaving, .left] {
            order = FullScreenOrder()
            XCTAssertEqual(handle(.show, at: 0), .enter)
            XCTAssertEqual(tick(at: 5), .close)
            XCTAssertNil(handle(late, at: 5.5), "\(late)")
            XCTAssertEqual(tick(at: 6), .enter, "\(late)")
        }
    }

    func testLateEndOfLeavingChangesNothing() {
        enter()
        XCTAssertEqual(handle(.hide, at: 10), .close)
        XCTAssertNil(tick(at: 15))
        XCTAssertFalse(order.isInUse)
        XCTAssertNil(handle(.left, at: 15.5))
        XCTAssertFalse(order.isInUse)
    }

    /// Whatever comes in whatever order, macOS gets one transition at a time and ends with what was wished last. Only when
    /// macOS doesn't answer in time, the next one may begin before that.
    func testRandomWishes() {
        var random = SystemRandomNumberGenerator()
        var byHand = 0, late = 0
        for _ in 0 ..< 2000 {
            order = FullScreenOrder()
            var time: TimeInterval = 0, wish = false, place = "desktop", done: TimeInterval = .infinity
            /// Answers for a window that was given up. Like `PictureStage`, the test passes them on until the next one opens.
            var lateAnswer: (time: TimeInterval, event: FullScreenOrder.Event)?
            var hidesNext = false
            func perform(_ action: FullScreenOrder.Action?) {
                switch action {
                case .enter:
                    XCTAssertEqual(place, "desktop")
                    lateAnswer = nil
                    let takesLong = Int.random(in: 0 ..< 10, using: &random) == 0
                    (place, done) = ("entering", time + .random(in: takesLong ? 5.5 ... 6.5 : 0.5 ... 1.5, using: &random))
                case .cover:
                    XCTAssertEqual(place, "desktop")
                    lateAnswer = nil
                    place = "covering"
                case .close:
                    XCTAssertNotEqual(place, "desktop")
                    XCTAssertNotEqual(place, "leaving")
                    if place == "full" {
                        (place, done) = ("leaving", time + 0.2)
                        break
                    }
                    if place == "entering" {
                        let answers = [FullScreenOrder.Event.entered, .failed, .leaving, .left]
                        lateAnswer = (done, answers.randomElement(using: &random)!)
                    }
                    (place, done) = ("desktop", .infinity)
                case .tellMac:
                    XCTAssertEqual(place, "leaving")
                    (wish, hidesNext) = (false, true)
                case nil: break
                }
            }
            for step in 0 ..< 500 {
                time += 0.1
                if hidesNext {
                    hidesNext = false
                    perform(handle(.hide, at: time))
                }
                if let answer = lateAnswer, time >= answer.time {
                    lateAnswer = nil
                    late += 1
                    let action = handle(answer.event, at: time)
                    // Only the next try may be due.
                    XCTAssertTrue([nil, .enter, .cover].contains(action), "\(answer.event) \(String(describing: action))")
                    perform(action)
                }
                if time >= done {
                    done = .infinity
                    if place == "leaving" {
                        place = "desktop"
                        perform(handle(.left, at: time))
                    } else if Int.random(in: 0 ..< 4, using: &random) == 0 {
                        place = "failed"
                        perform(handle(.failed, at: time))
                    } else {
                        place = "full"
                        perform(handle(.entered, at: time))
                    }
                }
                // Then 40 seconds of quiet.
                if step < 100, Int.random(in: 0 ..< 8, using: &random) == 0 {
                    if place == "full", wish, Bool.random(using: &random) {
                        byHand += 1
                        (place, done) = ("leaving", time + 1)
                        perform(handle(.leaving, at: time))
                    } else {
                        wish.toggle()
                        hidesNext = false
                        perform(handle(wish ? .show : .hide, at: time))
                    }
                }
                if order.isWaiting { perform(tick(isFullScreen: place == "full", at: time)) }
            }
            XCTAssertTrue(wish ? ["full", "covering"].contains(place) : place == "desktop", "\(wish) \(place)")
        }
        XCTAssertGreaterThan(byHand, 100)
        XCTAssertGreaterThan(late, 100)
    }
}
