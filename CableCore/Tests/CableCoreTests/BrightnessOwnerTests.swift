import CableCore
import XCTest

final class BrightnessOwnerTests: XCTestCase {
    private let book = Data([1]), mini = Data([2])
    private var owner = BrightnessOwner()

    override func setUp() { owner = BrightnessOwner() }

    func testALostConnectionCountsAfterTenSeconds() {
        XCTAssertEqual(owner.connected(book), .begin(book))
        XCTAssertNil(owner.nextTime)
        owner.lost(at: 100)
        XCTAssertEqual(owner.nextTime, 110)
        XCTAssertNil(owner.tick(at: 109.9))
        XCTAssertEqual(owner.tick(at: 110), .end)
        XCTAssertNil(owner.nextTime)
        XCTAssertNil(owner.tick(at: 200))
    }

    func testTheSameMacGoesOn() {
        _ = owner.connected(book)
        owner.lost(at: 100)
        XCTAssertNil(owner.connected(book))
        XCTAssertNil(owner.tick(at: 200))
    }

    /// `begin` ends the one before.
    func testAnotherMacTakesOverAtOnce() {
        _ = owner.connected(book)
        owner.lost(at: 100)
        XCTAssertEqual(owner.connected(mini), .begin(mini))
        XCTAssertNil(owner.tick(at: 200))
    }

    func testLeavingCountsAtOnce() {
        _ = owner.connected(book)
        XCTAssertEqual(owner.left(), .end)
        XCTAssertNil(owner.left())
        XCTAssertEqual(owner.connected(book), .begin(book))
    }

    /// The connection can stay, for the keys.
    func testDisplayOffStartsAnew() {
        XCTAssertNil(owner.displayTurnedOff())
        _ = owner.connected(book)
        XCTAssertEqual(owner.displayTurnedOff(), .begin(book))
    }

    func testDisplayOffAndThenLost() {
        _ = owner.connected(book)
        _ = owner.displayTurnedOff()
        owner.lost(at: 100)
        XCTAssertEqual(owner.tick(at: 110), .end)
    }

    func testLostWithoutAnOwner() {
        owner.lost(at: 100)
        XCTAssertNil(owner.nextTime)
        XCTAssertNil(owner.tick(at: 200))
    }
}
