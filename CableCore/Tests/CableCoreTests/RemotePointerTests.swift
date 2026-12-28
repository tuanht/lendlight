import CableCore
import XCTest

final class RemotePointerTests: XCTestCase {
    private let one = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    /// Right of `one`, and less tall.
    private let two = CGRect(x: 2560, y: 0, width: 1000, height: 800)

    /// What macOS keeps of a place.
    private func dropped(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x.rounded(.down), y: p.y.rounded(.down)) }

    func testSlowMovementAddsUp() {
        var pointer = RemotePointer(screens: [one])
        var place = CGPoint(x: 100, y: 100)
        for _ in 0 ..< 10 { place = pointer.move(dx: 0.1, dy: -0.1, actual: dropped(place)) }
        XCTAssertEqual(place.x, 101, accuracy: 0.001)
        XCTAssertEqual(place.y, 99, accuracy: 0.001)
    }

    func testOwnMouseTakesOver() {
        var pointer = RemotePointer(screens: [one])
        _ = pointer.move(dx: 0.5, dy: 0.5, actual: CGPoint(x: 100, y: 100))
        XCTAssertEqual(pointer.move(dx: 2, dy: 1, actual: CGPoint(x: 400, y: 100)), CGPoint(x: 402, y: 101))
        XCTAssertEqual(pointer.move(dx: 1, dy: 1, actual: CGPoint(x: 402, y: 401)), CGPoint(x: 403, y: 402), "in one direction only")
    }

    func testPointerStaysOnTheScreens() {
        var pointer = RemotePointer(screens: [one, two])
        // Down from the smaller screen, and right from the larger one below it.
        XCTAssertEqual(pointer.move(dx: 0, dy: 50, actual: CGPoint(x: 3000, y: 790)), CGPoint(x: 3000, y: 799))
        XCTAssertEqual(pointer.move(dx: 50, dy: 0, actual: CGPoint(x: 2550, y: 1200)), CGPoint(x: 2559, y: 1200))
        XCTAssertEqual(pointer.move(dx: 700, dy: 0, actual: CGPoint(x: 2550, y: 1200)), CGPoint(x: 2559, y: 1200), "no jump up to the other")

        var place = CGPoint(x: 2500, y: 700)
        for i in 0 ..< 5000 {
            place = pointer.move(dx: Double(i * 7919 % 601) - 300, dy: Double(i * 104729 % 401) - 200, actual: dropped(place))
            XCTAssertTrue(one.contains(place) || two.contains(place), "\(place)")
        }
    }

    func testTheEdgesOfAScreen() {
        var pointer = RemotePointer(screens: [one])
        XCTAssertEqual(pointer.move(dx: -10, dy: -10, actual: CGPoint(x: 5, y: 5)), CGPoint(x: 0, y: 0))
        XCTAssertEqual(pointer.move(dx: 1e6, dy: 1e6, actual: CGPoint(x: 0, y: 0)), CGPoint(x: 2559, y: 1439))
    }

    func testCrossingToTheOtherScreen() {
        var pointer = RemotePointer(screens: [one, two])
        XCTAssertEqual(pointer.move(dx: 20, dy: 0, actual: CGPoint(x: 2550, y: 400)), CGPoint(x: 2570, y: 400))
        var place = CGPoint(x: 2559, y: 400)
        for _ in 0 ..< 15 { place = pointer.move(dx: 0.1, dy: 0, actual: dropped(place)) }
        XCTAssertEqual(place.x, 2560.5, accuracy: 0.001, "slowly too")
    }

    /// After a change of the screens, the pointer can be beside all of them for a moment.
    func testAPointerBesideTheScreensComesBack() {
        var pointer = RemotePointer(screens: [one, two])
        XCTAssertEqual(pointer.move(dx: 1, dy: 0, actual: CGPoint(x: 5000, y: 100)), CGPoint(x: 3559, y: 100))
    }

    func testWithoutScreensThePointerStays() {
        for screens in [[], [CGRect.zero], [CGRect.null]] {
            var pointer = RemotePointer(screens: screens)
            for _ in 0 ..< 3 {
                XCTAssertEqual(pointer.move(dx: 10, dy: 10, actual: CGPoint(x: 100, y: 100)), CGPoint(x: 100, y: 100))
            }
        }
    }
}
