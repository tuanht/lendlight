import CableCore
import XCTest

final class GestureSharingTests: XCTestCase {
    /// Until both Macs have passed the test, the MacBook reacts to its own gestures as always.
    func testNothingIsSharedByDefault() {
        XCTAssertEqual(InputDefaults.gestures, [])
        XCTAssertEqual(InputDefaults.gesturesAsShortcuts, [])
        XCTAssertTrue(GestureSharing.standard.isEmpty)
        XCTAssertTrue(GestureKind.allCases.allSatisfy { GestureSharing.standard.way(of: $0) == nil })
    }

    func testStepsComeBeforeTheShortcut() {
        let sharing = GestureSharing(steps: [.magnify, .swipeSideways], shortcuts: [.swipeSideways, .swipeUpDown])
        XCTAssertEqual(sharing.way(of: .magnify), .steps)
        XCTAssertEqual(sharing.way(of: .swipeSideways), .steps)
        XCTAssertEqual(sharing.way(of: .swipeUpDown), .shortcut)
        XCTAssertNil(sharing.way(of: .rotate))
        XCTAssertFalse(sharing.isEmpty)
    }

    func testOnlySwipesWithAShortcutHaveOne() {
        let sharing = GestureSharing(steps: [], shortcuts: Set(GestureKind.allCases))
        XCTAssertEqual(GestureKind.allCases.filter { sharing.way(of: $0) != nil }, [.swipeSideways, .swipeUpDown])
        XCTAssertTrue(GestureSharing(steps: [], shortcuts: [.magnify, .spread]).isEmpty)
    }

    /// Keys are nothing new for it.
    func testAnIMacThatDoesNotKnowGestures() {
        let sharing = GestureSharing(steps: [.magnify, .swipeSideways], shortcuts: [.swipeSideways]).withoutSteps
        XCTAssertNil(sharing.way(of: .magnify))
        XCTAssertEqual(sharing.way(of: .swipeSideways), .shortcut)
    }
}
