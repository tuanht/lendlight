import CableCore
import XCTest

final class EdgeCrossingTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private lazy var right = EdgeCrossing(edge: .right, screen: screen, span: 0...900)

    private func push(_ dx: Double, x: Double = 1439, y: Double = 450, buttonHeld: Bool = false) -> Double? {
        right.moved(dx: dx, dy: 0, at: CGPoint(x: x, y: y), buttonHeld: buttonHeld)
    }

    func testNoCrossingWithoutAPush() {
        var c = EdgeCrossing(edge: .right, screen: CGRect(x: 0, y: 0, width: 1440, height: 900), span: 0...900)
        XCTAssertNil(c.moved(dx: 12, dy: 0, at: CGPoint(x: 1439, y: 450), buttonHeld: false))
        XCTAssertEqual(c.moved(dx: 12, dy: 0, at: CGPoint(x: 1439, y: 450), buttonHeld: false)!, 0.5, accuracy: 0.001)
    }

    func testMovingAwayStartsThePushAgain() {
        XCTAssertNil(push(12))
        XCTAssertNil(push(-5, x: 1434))
        XCTAssertNil(push(12))
        XCTAssertNotNil(push(20))
    }

    /// Also when macOS still reports the pointer at the edge.
    func testAnyStepBackCounts() {
        XCTAssertNil(push(19))
        XCTAssertNil(push(-0.1))
        XCTAssertNil(push(19))
        XCTAssertNotNil(push(1))
    }

    func testExactlyThePushCrosses() {
        XCTAssertNil(push(InputDefaults.push - 0.5))
        XCTAssertNotNil(push(0.5))
    }

    /// The way to the edge is no push, however fast it was.
    func testReachingTheEdgeIsNoPush() {
        XCTAssertNil(push(0, x: 1339))
        XCTAssertNil(push(110), "10 points further than the edge")
        XCTAssertNil(push(9))
        XCTAssertNotNil(push(1))
    }

    func testMovingAlongTheEdgeKeepsThePush() {
        XCTAssertNil(push(12))
        XCTAssertNil(right.moved(dx: 0, dy: 90, at: CGPoint(x: 1439, y: 540), buttonHeld: false))
        XCTAssertEqual(push(12, y: 540)!, 0.6, accuracy: 0.001)
    }

    func testTheNextCrossingNeedsAPushToo() {
        XCTAssertNotNil(push(25))
        XCTAssertNil(push(12))
        XCTAssertNotNil(push(12))
    }

    /// After the pointer was put at the edge, macOS gives the next movement the whole way as well, also when it goes back.
    func testTheFirstMovementCanBeLeftOut() {
        var c = EdgeCrossing(edge: .top, screen: screen, span: 0...1440, skipsFirst: true)
        let place = CGPoint(x: 1439, y: 0)
        XCTAssertNil(c.moved(dx: 0, dy: -377, at: place, buttonHeld: false))
        XCTAssertNil(c.moved(dx: 0, dy: 6, at: place, buttonHeld: false))
        XCTAssertNil(c.moved(dx: 0, dy: -19, at: place, buttonHeld: false))
        XCTAssertNotNil(c.moved(dx: 0, dy: -1, at: place, buttonHeld: false))
    }

    func testNoCrossingOutsideTheSharedPartOrWithAButton() {
        right = EdgeCrossing(edge: .right, screen: screen, span: 300...900)
        for y in [0.0, 299] { XCTAssertNil(push(50, y: y)) }
        XCTAssertNil(push(12, y: 300), "a push outside doesn't count")
        XCTAssertNotNil(push(12, y: 300))

        XCTAssertNil(push(50, buttonHeld: true))
        XCTAssertNil(push(12), "a push with a button doesn't count")
        XCTAssertNotNil(push(12))
    }

    /// 0 to 1 is the whole edge of the other Mac's screen.
    func testThePlaceIsMeasuredAlongTheSharedPart() {
        right = EdgeCrossing(edge: .right, screen: screen, span: 300...900)
        for (y, place) in [(300.0, 0.0), (600, 0.5), (900, 1)] {
            XCTAssertEqual(push(25, y: y) ?? -1, place, accuracy: 0.001, "\(y)")
        }
        XCTAssertNil(push(25, y: 299))
    }

    func testNoCrossingAwayFromTheEdge() {
        XCTAssertNil(push(50, x: 700))
        XCTAssertNil(push(50, x: 1437))
        XCTAssertNil(push(50, x: 2000), "on a screen further right")
    }

    func testAllFourEdges() {
        let screen = CGRect(x: -1000, y: 200, width: 1000, height: 500)
        let cases: [(ScreenEdge, ClosedRange<Double>, dx: Double, dy: Double, CGPoint, Double)] = [
            (.left, 200...700, -10, 0, CGPoint(x: -1000, y: 325), 0.25),
            (.right, 200...700, 10, 0, CGPoint(x: -1, y: 325), 0.25),
            (.top, -1000...0, 0, -10, CGPoint(x: -250, y: 200), 0.75),
            (.bottom, -1000...0, 0, 10, CGPoint(x: -250, y: 699), 0.75),
        ]
        for (edge, span, dx, dy, place, position) in cases {
            var c = EdgeCrossing(edge: edge, screen: screen, span: span)
            XCTAssertNil(c.moved(dx: -dx, dy: -dy, at: place, buttonHeld: false), "\(edge)")
            XCTAssertNil(c.moved(dx: dx, dy: dy, at: place, buttonHeld: false), "\(edge)")
            XCTAssertEqual(c.moved(dx: dx, dy: dy, at: place, buttonHeld: false) ?? -1, position, accuracy: 0.001, "\(edge)")
        }
    }

    func testAnEmptySharedPartNeverCrosses() {
        right = EdgeCrossing(edge: .right, screen: screen, span: 450...450)
        for _ in 0 ..< 5 { XCTAssertNil(push(50, y: 450)) }
    }

    /// The way back ends where the way over began.
    func testThePlaceAtTheEdge() {
        let screen = CGRect(x: 100, y: 50, width: 1000, height: 800)
        for (edge, place) in [(ScreenEdge.left, CGPoint(x: 100, y: 350)), (.right, CGPoint(x: 1099, y: 350))] {
            XCTAssertEqual(EdgeCrossing(edge: edge, screen: screen, span: 250 ... 650).place(at: 0.25), place)
        }
        for (edge, place) in [(ScreenEdge.top, CGPoint(x: 600, y: 50)), (.bottom, CGPoint(x: 600, y: 849))] {
            XCTAssertEqual(EdgeCrossing(edge: edge, screen: screen, span: 100 ... 1100).place(at: 0.5), place)
        }
        XCTAssertEqual(EdgeCrossing(edge: .left, screen: screen, span: 50 ... 850).place(at: 1), CGPoint(x: 100, y: 849), "on the screen")
    }
}
