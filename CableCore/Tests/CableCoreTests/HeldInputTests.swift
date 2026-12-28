import CableCore
import XCTest

final class HeldInputTests: XCTestCase {
    private func key(_ usage: UInt32, _ isDown: Bool, isRepeat: Bool = false) -> InputEvent {
        .key(usage: usage, isDown: isDown, isRepeat: isRepeat)
    }

    func testReleaseAllReleasesOnceLastFirst() {
        var held = HeldInput()
        held.note(key(0x0700E1, true))
        held.note(key(0x070004, true))
        held.note(.button(number: 0, isDown: true, clickCount: 2))
        XCTAssertEqual(held.releaseAll(), [.button(number: 0, isDown: false, clickCount: 2), key(0x070004, false), key(0x0700E1, false)])
        XCTAssertEqual(held.releaseAll(), [])
    }

    func testReleasedByItself() {
        var held = HeldInput()
        held.note(key(0x0700E1, true)); held.note(key(0x070004, true)); held.note(key(0x0700E1, false))
        held.note(.button(number: 1, isDown: true, clickCount: 1)); held.note(.button(number: 1, isDown: false, clickCount: 1))
        XCTAssertEqual(held.releaseAll(), [key(0x070004, false)])
    }

    func testRepeatsCountOnceAndKeepTheOrder() {
        var held = HeldInput()
        held.note(key(0x070004, true)); held.note(key(0x0700E1, true)); held.note(key(0x070004, true, isRepeat: true))
        XCTAssertEqual(held.releaseAll(), [key(0x0700E1, false), key(0x070004, false)])
    }

    func testAKeyAndAButtonWithTheSameNumber() {
        var held = HeldInput()
        held.note(key(1, true)); held.note(.button(number: 1, isDown: true, clickCount: 1)); held.note(key(1, false))
        XCTAssertEqual(held.releaseAll(), [.button(number: 1, isDown: false, clickCount: 1)])
    }

    /// Only the caller of `releaseAll()` can play the releases, so noting an event must not lose them.
    func testOtherEventsChangeNothing() {
        var held = HeldInput()
        held.note(key(0x070004, true))
        for event in [.releaseAll, .enter(edge: .left, position: 0), .stopped, .alive, .move(dx: 1, dy: 1),
                      key(0x070005, false)] as [InputEvent] { held.note(event) }
        XCTAssertEqual(held.releaseAll(), [key(0x070004, false)])
    }
}
