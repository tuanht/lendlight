import CableCore
import XCTest

final class ControlQuestionTests: XCTestCase {
    private let mac = Data([1]), other = Data([2])

    func testOneRequestOneQuestion() {
        var q = ControlQuestion()
        XCTAssertEqual(q.wants(mac, at: 0), 0)
        let shown = q.show(at: 0)
        XCTAssertEqual(shown?.publicKey, mac)
        XCTAssertNil(q.wants(mac, at: 1), "it is there already")
        XCTAssertNil(q.show(at: 100))
        XCTAssertTrue(q.answered(shown!))
        XCTAssertFalse(q.answered(shown!), "only one answer counts")
    }

    func testAFloodShowsOneQuestion() {
        var q = ControlQuestion()
        var count = 0, dues: [TimeInterval] = []
        for step in 0 ..< 400 {
            let time = Double(step) * 0.01
            if let wait = q.wants(mac, at: time) { dues.append(time + wait) }
            for due in dues where due <= time { count += q.show(at: time) == nil ? 0 : 1 }
            dues.removeAll { $0 <= time }
            _ = q.withdraw(mac)
        }
        XCTAssertEqual(count, 1)
    }

    func testItComesBackAfterAPause() throws {
        var q = ControlQuestion()
        _ = q.wants(mac, at: 0)
        _ = q.show(at: 0)
        XCTAssertTrue(q.withdraw(mac))
        let wait = try XCTUnwrap(q.wants(mac, at: 1))
        XCTAssertEqual(wait, 4)
        XCTAssertNil(q.show(at: 2))
        XCTAssertNotNil(q.show(at: 1 + wait))
    }

    func testAnAnswerAfterTheEndDoesNotCount() throws {
        var q = ControlQuestion()
        _ = q.wants(mac, at: 0)
        let first = try XCTUnwrap(q.show(at: 0))
        XCTAssertFalse(q.withdraw(other))
        XCTAssertTrue(q.withdraw(mac))
        XCTAssertFalse(q.withdraw(mac))
        XCTAssertFalse(q.answered(first))
        _ = q.wants(mac, at: 10)
        XCTAssertNotNil(q.show(at: 10))
        XCTAssertFalse(q.answered(first), "nor for the next question")
    }

    func testNobodyIsAskedForAMacThatLeft() {
        var q = ControlQuestion()
        _ = q.wants(mac, at: 0)
        XCTAssertFalse(q.withdraw(mac))
        XCTAssertNil(q.show(at: 0))
    }

    // MARK: What counts as an answer

    func testAClickAlreadyUnderWayIsNoAnswer() {
        let rule = AnswerRule(shownAt: 100)
        XCTAssertFalse(rule.counts(at: 99.9, isPlayed: false))
        XCTAssertFalse(rule.counts(at: 100.2, isPlayed: false), "nobody has read it yet")
        XCTAssertTrue(rule.counts(at: 101, isPlayed: false))
    }

    func testAMacCannotAnswerForItself() {
        XCTAssertFalse(AnswerRule(shownAt: 100).counts(at: 200, isPlayed: true))
    }
}
