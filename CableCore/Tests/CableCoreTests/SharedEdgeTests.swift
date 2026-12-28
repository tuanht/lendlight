import CableCore
import CoreGraphics
import XCTest

final class SharedEdgeTests: XCTestCase {
    private let own = SharedEdge.Screen(id: "own", frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    private let second = SharedEdge.Screen(id: "second", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))

    func testEverySide() throws {
        let size = CGSize(width: 2560, height: 1440)
        for (origin, edge, start, end) in [(CGPoint(x: 1440, y: 0), ScreenEdge.right, 0.0, 1.0), (CGPoint(x: -2560, y: 450), .left, 0.5, 1),
                                           (CGPoint(x: 720, y: -1440), .top, 0.5, 1), (CGPoint(x: -1840, y: 900), .bottom, 0, 0.5)] {
            let shared = try XCTUnwrap(SharedEdge(of: CGRect(origin: origin, size: size), with: [own]))
            XCTAssertEqual(shared.edge, edge)
            XCTAssertEqual(shared.screen, "own")
            XCTAssertEqual(shared.start, start, accuracy: 0.001)
            XCTAssertEqual(shared.end, end, accuracy: 0.001)
        }
    }

    func testTheLongestPartCounts() {
        // 180 points of the second screen, 900 of the own one.
        let display = CGRect(x: 0, y: 900, width: 1440, height: 810)
        let beside = SharedEdge.Screen(id: "second", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(SharedEdge(of: display, with: [beside, own])?.screen, "own")
    }

    func testCornersAndGapsAreNoEdge() {
        XCTAssertNil(SharedEdge(of: CGRect(x: 1440, y: 900, width: 100, height: 100), with: [own]))
        XCTAssertNil(SharedEdge(of: CGRect(x: 1500, y: 0, width: 100, height: 100), with: [own]))
        XCTAssertNil(SharedEdge(of: own.frame, with: [own]), "mirrored")
        XCTAssertNil(SharedEdge(of: CGRect(x: 1440, y: 0, width: 100, height: 100), with: []))
    }

    /// Without the display, macOS may move the other screens, so the place is worked out anew.
    func testThePlaceFollowsItsScreen() {
        let shared = SharedEdge(of: CGRect(x: 1440, y: 450, width: 2560, height: 1440), with: [own])
        let moved = SharedEdge.Screen(id: "own", frame: CGRect(x: 100, y: 200, width: 1000, height: 800))
        let place = SharedEdge.place(of: shared, on: [second, moved], main: second.frame)
        XCTAssertEqual(place.edge, .right)
        XCTAssertEqual(place.screen, moved.frame)
        XCTAssertEqual(place.span, 600 ... 1000)
    }

    func testWithoutOneItIsTheRightOfTheMainScreen() {
        let gone = SharedEdge(of: CGRect(x: -2560, y: 0, width: 640, height: 480), with: [second])
        XCTAssertNotNil(gone)
        for shared in [nil, gone] {
            let place = SharedEdge.place(of: shared, on: [own], main: own.frame)
            XCTAssertEqual(place.edge, .right)
            XCTAssertEqual(place.screen, own.frame)
            XCTAssertEqual(place.span, 0 ... 900)
        }
    }

    func testStored() {
        let shared = SharedEdge(of: CGRect(x: 1440, y: 450, width: 2560, height: 1440), with: [own])!
        XCTAssertEqual(SharedEdge(stored: shared.stored), shared)
        XCTAssertNil(SharedEdge(stored: nil))
        XCTAssertNil(SharedEdge(stored: "text"))
        XCTAssertNil(SharedEdge(stored: ["edge": 9, "screen": "own", "start": 0.0, "end": 1.0] as [String: Any]))
        XCTAssertNil(SharedEdge(stored: ["edge": 1, "screen": "own", "start": 1.0, "end": 0.0] as [String: Any]))
        XCTAssertNil(SharedEdge(stored: ["edge": 1, "screen": "own", "start": Double.nan, "end": 1.0] as [String: Any]))
    }
}
