import CableCore
import XCTest

/// Values as macOS 27.0.1 gave them for events made in memory, and as the sources named in `GestureFields` describe real ones.
final class GestureFieldsTests: XCTestCase {
    private let before26 = GestureSigns(macOS: 15, isScrollingNatural: true)
    private let on26 = GestureSigns(macOS: 26, isScrollingNatural: true)
    private let on27 = GestureSigns(macOS: 27, isScrollingNatural: true)

    private func gesture(_ kind: Int64, _ value: Double, _ phase: Int64) -> GestureFields {
        GestureFields(type: 29, kind: kind, phase: phase, value: value)
    }

    private func swipe(_ motion: Int64, _ progress: Double, _ phase: Int64, x: Double = 0, y: Double = 0) -> GestureFields {
        GestureFields(type: 30, kind: 23, phase: phase, motion: motion, progress: progress, velocityX: x, velocityY: y)
    }

    private func step(_ kind: GestureKind, _ phase: GesturePhase, _ amount: Double, x: Double = 0, y: Double = 0) -> GestureStep {
        GestureStep(kind: kind, phase: phase, amount: amount, velocityX: x, velocityY: y)
    }

    // MARK: Reading

    func testPinchAndRotation() {
        for signs in [before26, on26, on27] {
            XCTAssertEqual(gesture(8, 0, 1).step(signs), step(.magnify, .began, 0))
            XCTAssertEqual(gesture(8, 0.03, 2).step(signs), step(.magnify, .changed, 0.03))
            XCTAssertEqual(gesture(8, -0.03, 4).step(signs), step(.magnify, .ended, -0.03))
            XCTAssertEqual(gesture(5, -1.5, 2).step(signs), step(.rotate, .changed, -1.5))
            XCTAssertEqual(gesture(5, 0, 8).step(signs), step(.rotate, .cancelled, 0))
            XCTAssertEqual(gesture(8, 0, 128).step(signs), step(.magnify, .mayBegin, 0))
        }
    }

    /// `GesturePhases` drops a double tap with any other phase.
    func testDoubleTapHasNoPhase() {
        for phase in [0, 1, 2, 4, 8, 128, 3] as [Int64] {
            XCTAssertEqual(gesture(22, .nan, phase).step(on27), step(.smartMagnify, .none, 0), "\(phase)")
        }
    }

    func testSwipesByTheirMotion() {
        XCTAssertEqual(swipe(1, 0.25, 2).step(on26), step(.swipeSideways, .changed, 0.25))
        XCTAssertEqual(swipe(2, 0.25, 2).step(on26), step(.swipeUpDown, .changed, 0.25))
        XCTAssertEqual(swipe(3, -0.25, 1).step(on26), step(.spread, .began, -0.25))
        XCTAssertEqual(swipe(2, 1.25, 4, x: 0.5, y: 2).step(on26), step(.swipeUpDown, .ended, 1.25, x: 0.5, y: 2))
    }

    func testRightIsPositiveInEveryVersion() {
        let right = step(.swipeSideways, .ended, 0.5, x: 2, y: 0)
        XCTAssertEqual(swipe(1, -0.5, 4, x: -2).step(before26), right)
        XCTAssertEqual(swipe(1, 0.5, 4, x: 2).step(on26), right)
        XCTAssertEqual(swipe(1, 0.5, 4, x: 2).step(on27), right)
        XCTAssertEqual(swipe(2, 0.5, 2).step(before26), step(.swipeUpDown, .changed, 0.5), "only sideways was turned around")
    }

    func testAttachedEventIsReadWhenTheFieldsAreEmpty() {
        var fields = GestureFields(type: 30)
        XCTAssertNil(fields.step(on27), "nothing attached")
        fields.attached = .init(type: 23, phase: 2, motion: 1, progress: -0.5, velocityX: -2, velocityY: 0)
        XCTAssertEqual(fields.step(on27), step(.swipeSideways, .changed, 0.5, x: 2))
        XCTAssertEqual(fields.step(GestureSigns(macOS: 27, isScrollingNatural: false)), step(.swipeSideways, .changed, -0.5, x: -2))
        fields.attached?.motion = 2
        XCTAssertEqual(fields.step(on27)?.amount, -0.5, "only sideways depends on that setting")
        fields.attached?.type = 9
        XCTAssertNil(fields.step(on27), "only its velocity")
    }

    func testFieldsComeBeforeTheAttachedEvent() {
        var fields = swipe(1, 0.25, 2)
        fields.attached = .init(type: 23, phase: 4, motion: 2, progress: 1, velocityX: 0, velocityY: 0)
        XCTAssertEqual(fields.step(on27), step(.swipeSideways, .changed, 0.25))
    }

    func testWhatIsNotKnownIsNil() {
        // 61 and 62 are the beginning and end of any touch, 16 is a swipe between pages.
        for kind in [0, 6, 16, 23, 61, 62, -1, .max] as [Int64] { XCTAssertNil(gesture(kind, 1, 2).step(on27), "\(kind)") }
        for kind in [0, 5, 8, 22, .min] as [Int64] {
            XCTAssertNil(GestureFields(type: 30, kind: kind, phase: 2, motion: 1).step(on27), "\(kind)")
        }
        for motion in [0, 4, -1, .max] as [Int64] { XCTAssertNil(swipe(motion, 0.5, 2).step(on27), "\(motion)") }
        for phase in [0, 3, 5, 16, 64, 255, -1, .max] as [Int64] {
            XCTAssertNil(gesture(8, 0.5, phase).step(on27), "\(phase)")
            XCTAssertNil(swipe(1, 0.5, phase).step(on27), "\(phase)")
        }
        for type in [0, 22, 28, 31, .max] as [UInt32] { XCTAssertNil(GestureFields(type: type, kind: 8, phase: 2).step(on27), "\(type)") }
    }

    func testNumbersThatAreNoneAreNil() {
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(gesture(8, value, 2).step(on27))
            XCTAssertNil(swipe(1, value, 2).step(on27))
            XCTAssertNil(swipe(1, 0.5, 4, x: value).step(on27))
            XCTAssertNil(swipe(1, 0.5, 4, y: value).step(on27))
        }
    }

    /// The iMac closes the connection at a value beyond the limit.
    func testHugeNumbersCanStillBeSent() throws {
        let huge = try XCTUnwrap(swipe(2, 1e300, 2, x: -1e300, y: 1e7).step(on27))
        XCTAssertEqual(huge, step(.swipeUpDown, .changed, 1_000_000, x: -1_000_000, y: 1_000_000))
        let packet = InputPacket(sequence: 1, nanos: 0, event: .gesture(huge))
        XCTAssertEqual(try InputPacket(decoding: packet.encoded()), packet)
    }

    // MARK: Making

    func testWhatIsMadeForAnIMac() {
        XCTAssertEqual(GestureFields(step(.magnify, .changed, 0.5)), gesture(8, 0.5, 2))
        XCTAssertEqual(GestureFields(step(.rotate, .ended, -2)), gesture(5, -2, 4))
        XCTAssertEqual(GestureFields(step(.smartMagnify, .none, 0)), gesture(22, 0, 0))
        XCTAssertEqual(GestureFields(step(.swipeSideways, .ended, 0.5, x: 3)), swipe(1, 0.5, 4, x: 3), "to the right is positive")
        XCTAssertEqual(GestureFields(step(.spread, .began, 0)), swipe(3, 0, 1))
    }

    /// Seen with a MacBook on macOS 27 and an iMac on macOS 15: with the same sign, these went the wrong way.
    func testUpDownAndSpreadAreTurnedAroundForAnIMac() {
        XCTAssertEqual(GestureFields(step(.swipeUpDown, .cancelled, 0.5)), swipe(2, -0.5, 8))
        XCTAssertEqual(GestureFields(step(.swipeUpDown, .ended, -0.5, x: 2, y: 3)), swipe(2, 0.5, 4, x: -2, y: -3))
        XCTAssertEqual(GestureFields(step(.spread, .ended, 0.25, x: -1, y: 1)), swipe(3, -0.25, 4, x: 1, y: -1))
    }

    func testNothingIsMadeOutOfACourseWithoutAPhase() {
        for kind in [GestureKind.magnify, .rotate, .swipeSideways, .swipeUpDown, .spread] {
            for phase in [GesturePhase.none, .mayBegin] { XCTAssertNil(GestureFields(step(kind, phase, 0)), "\(kind) \(phase)") }
        }
        XCTAssertNil(GestureFields(step(.smartMagnify, .began, 0)))
        XCTAssertNil(GestureFields(step(.magnify, .changed, .nan)))
        XCTAssertNil(GestureFields(step(.swipeSideways, .ended, 0, x: .infinity)))
    }

    func testMadeAndReadAgain() {
        for kind in GestureKind.allCases where kind != .smartMagnify {
            for phase in [GesturePhase.began, .changed, .ended, .cancelled] {
                let one = step(kind, phase, 0.25)
                let isTurned = kind == .swipeUpDown || kind == .spread
                XCTAssertEqual(GestureFields(one)?.step(on26), step(kind, phase, isTurned ? -0.25 : 0.25))
            }
        }
    }
}
