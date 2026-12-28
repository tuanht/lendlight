import CableCore
import XCTest

final class GesturePhasesTests: XCTestCase {
    private func step(_ kind: GestureKind, _ phase: GesturePhase, _ amount: Double = 0) -> GestureStep {
        GestureStep(kind: kind, phase: phase, amount: amount, velocityX: amount * 2, velocityY: -amount)
    }

    func testCompletePinchPassesUnchanged() {
        var phases = GesturePhases()
        for one in [step(.magnify, .began, 0.01), step(.magnify, .changed, 0.125), step(.magnify, .changed, -0.25),
                    step(.magnify, .ended, 0.0625)] {
            XCTAssertEqual(phases.accept(one), [one])
        }
        XCTAssertEqual(phases.cancelOpen(), [], "nothing is open after a complete gesture")
    }

    func testStepWithoutABeginningIsDropped() {
        for phase in [GesturePhase.changed, .ended, .cancelled] {
            var phases = GesturePhases()
            XCTAssertEqual(phases.accept(step(.swipeSideways, phase, 0.5)), [], "\(phase)")
            XCTAssertEqual(phases.cancelOpen(), [], "\(phase)")
        }
    }

    func testStepsAfterTheEndAreDropped() {
        for end in [GesturePhase.ended, .cancelled] {
            var phases = GesturePhases()
            _ = phases.accept(step(.spread, .began))
            XCTAssertEqual(phases.accept(step(.spread, end, 0.5)), [step(.spread, end, 0.5)])
            XCTAssertEqual(phases.accept(step(.spread, .changed, 0.5)), [], "\(end)")
            XCTAssertEqual(phases.accept(step(.spread, end)), [], "\(end)")
        }
    }

    func testNewGestureCancelsTheOpenOne() {
        var phases = GesturePhases()
        _ = phases.accept(step(.swipeSideways, .began))
        XCTAssertEqual(phases.accept(step(.magnify, .began, 0.5)), [step(.swipeSideways, .cancelled), step(.magnify, .began, 0.5)])
        XCTAssertEqual(phases.accept(step(.swipeSideways, .changed, 0.5)), [], "the cancelled one is over")
        XCTAssertEqual(phases.accept(step(.magnify, .changed, 0.5)), [step(.magnify, .changed, 0.5)])
    }

    func testSecondBeginningOfTheSameKindCancelsTheFirst() {
        var phases = GesturePhases()
        _ = phases.accept(step(.swipeUpDown, .began))
        XCTAssertEqual(phases.accept(step(.swipeUpDown, .began, 0.5)), [step(.swipeUpDown, .cancelled), step(.swipeUpDown, .began, 0.5)])
        XCTAssertEqual(phases.cancelOpen(), [GestureStep(kind: .swipeUpDown, phase: .cancelled, amount: 0.5, velocityX: 0, velocityY: 0)])
    }

    func testStepOfAnotherKindLeavesTheOpenOneAlone() {
        for phase in [GesturePhase.changed, .ended, .cancelled] {
            var phases = GesturePhases()
            _ = phases.accept(step(.swipeSideways, .began))
            XCTAssertEqual(phases.accept(step(.rotate, phase, 0.5)), [], "\(phase)")
            XCTAssertEqual(phases.accept(step(.swipeSideways, .ended, 0.5)), [step(.swipeSideways, .ended, 0.5)], "\(phase)")
        }
    }

    func testMayBeginAndNoneAreNoBeginning() {
        for phase in [GesturePhase.mayBegin, .none] {
            var phases = GesturePhases()
            XCTAssertEqual(phases.accept(step(.magnify, phase, 0.5)), [], "\(phase)")
            XCTAssertEqual(phases.accept(step(.magnify, .changed, 0.5)), [], "\(phase)")
            _ = phases.accept(step(.magnify, .began))
            XCTAssertEqual(phases.accept(step(.magnify, phase, 0.5)), [], "\(phase) in the middle")
            XCTAssertEqual(phases.accept(step(.magnify, .changed, 0.5)), [step(.magnify, .changed, 0.5)], "\(phase) ends nothing")
        }
    }

    func testDoubleTapPassesAloneAndOpensNothing() {
        var phases = GesturePhases()
        XCTAssertEqual(phases.accept(step(.smartMagnify, .none, 0.5)), [step(.smartMagnify, .none, 0.5)])
        XCTAssertEqual(phases.cancelOpen(), [])
    }

    func testDoubleTapWithAPhaseIsDroppedAndCancelsNothing() {
        for phase in [GesturePhase.mayBegin, .began, .changed, .ended, .cancelled] {
            var phases = GesturePhases()
            XCTAssertEqual(phases.accept(step(.smartMagnify, phase)), [], "\(phase)")
            XCTAssertEqual(phases.cancelOpen(), [], "\(phase) opens nothing")
            _ = phases.accept(step(.swipeSideways, .began))
            XCTAssertEqual(phases.accept(step(.smartMagnify, phase)), [], "\(phase)")
            XCTAssertEqual(phases.accept(step(.swipeSideways, .changed, 0.5)), [step(.swipeSideways, .changed, 0.5)], "\(phase)")
        }
    }

    func testDoubleTapCancelsTheOpenGesture() {
        var phases = GesturePhases()
        _ = phases.accept(step(.swipeSideways, .began))
        XCTAssertEqual(phases.accept(step(.smartMagnify, .none, 0.5)),
                       [step(.swipeSideways, .cancelled), step(.smartMagnify, .none, 0.5)])
        XCTAssertEqual(phases.accept(step(.swipeSideways, .changed, 0.5)), [], "the swipe is over")
        XCTAssertEqual(phases.accept(step(.swipeSideways, .ended, 0.5)), [], "the swipe is over")
        XCTAssertEqual(phases.cancelOpen(), [])
    }

    /// The amount of a pinch or rotation is what one step adds.
    func testCreatedStepAddsNothingToAPinch() {
        for kind in [GestureKind.magnify, .rotate] {
            var phases = GesturePhases()
            _ = phases.accept(step(kind, .began, 0.5))
            _ = phases.accept(step(kind, .changed, 0.75))
            XCTAssertEqual(phases.cancelOpen(), [step(kind, .cancelled)])
        }
    }

    /// The amount of a swipe is how far it has come, so 0 could make the desktop jump back before it settles.
    func testCreatedStepLeavesASwipeWhereItWas() {
        for kind in [GestureKind.swipeSideways, .swipeUpDown, .spread] {
            let cancelled = GestureStep(kind: kind, phase: .cancelled, amount: 0.75, velocityX: 0, velocityY: 0)
            for next in [nil, step(.magnify, .began, 0.25)] {
                var phases = GesturePhases()
                _ = phases.accept(step(kind, .began, 0.5))
                _ = phases.accept(step(kind, .changed, 0.75))
                XCTAssertEqual(next.map { phases.accept($0) } ?? phases.cancelOpen(), [cancelled] + (next.map { [$0] } ?? []))
            }
        }
    }

    func testIsOpen() {
        var phases = GesturePhases()
        XCTAssertNil(phases.openKind)
        _ = phases.accept(step(.rotate, .began))
        XCTAssertEqual(phases.openKind, .rotate)
        _ = phases.accept(step(.rotate, .ended))
        XCTAssertNil(phases.openKind)
    }

    func testLostInputCancelsOnce() {
        var phases = GesturePhases()
        XCTAssertEqual(phases.cancelOpen(), [])
        _ = phases.accept(step(.swipeSideways, .began))
        XCTAssertEqual(phases.cancelOpen(), [step(.swipeSideways, .cancelled)])
        XCTAssertEqual(phases.cancelOpen(), [])
        XCTAssertEqual(phases.accept(step(.swipeSideways, .changed, 0.5)), [], "its rest comes too late")
    }
}
