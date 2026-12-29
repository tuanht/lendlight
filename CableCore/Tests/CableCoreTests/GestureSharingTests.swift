import CableCore
import XCTest

final class GestureSharingTests: XCTestCase {
    /// Only what was tested on both Macs. The MacBook reacts to the others itself, as always.
    func testOnlyTestedGesturesAreSharedByDefault() {
        XCTAssertEqual(InputDefaults.gestures, [.swipeSideways, .swipeUpDown, .spread])
        XCTAssertEqual(InputDefaults.gesturesAsShortcuts, [])
        XCTAssertEqual(InputDefaults.gesturesThatEndHere, [])
        XCTAssertEqual(GestureKind.allCases.filter { GestureSharing.standard.way(of: $0) == .steps }, [.swipeSideways, .swipeUpDown, .spread])
        XCTAssertEqual(GestureSharing.standard.kinds, InputDefaults.gestures)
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

    /// The Dock of this Mac may have to hear that a swipe is over.
    func testOnlyTheRealEndOfASwipeIsLeftHere() {
        let sharing = GestureSharing(steps: Set(GestureKind.allCases), endsHere: [.swipeSideways, .magnify])
        for kind in GestureKind.allCases {
            for phase in [GesturePhase.none, .mayBegin, .began, .changed, .ended, .cancelled] {
                XCTAssertEqual(sharing.endsHere(kind, phase), kind == .swipeSideways && phase == .ended, "\(kind) \(phase)")
            }
        }
        XCTAssertTrue(sharing.withoutSteps.endsHere(.swipeSideways, .ended), "it may still become a shortcut")
        XCTAssertTrue(GestureSharing(steps: [], endsHere: [.spread]).isEmpty)
        XCTAssertFalse(GestureSharing.standard.endsHere(.swipeSideways, .ended))
    }
}
