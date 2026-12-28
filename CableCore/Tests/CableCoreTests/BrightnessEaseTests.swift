import CableCore
import XCTest

final class BrightnessEaseTests: XCTestCase {
    func testStartsAndEndsExactly() {
        let ease = BrightnessEase(from: 0.3, to: 0.7, at: 10, over: 1)
        XCTAssertEqual(ease.level(at: 10), 0.3)
        XCTAssertEqual(ease.level(at: 11), 0.7)
        XCTAssertEqual(ease.level(at: 15), 0.7)
        XCTAssertEqual(ease.level(at: 9), 0.3)
        XCTAssertFalse(ease.isOver(at: 10.99))
        XCTAssertTrue(ease.isOver(at: 11))
    }

    func testWithoutTimeItIsThereAtOnce() {
        XCTAssertEqual(BrightnessEase(from: 0.3, to: 0.7, at: 10, over: 0).level(at: 10), 0.7)
    }

    /// One step of the keys, spread over a second at 60 Hz.
    func testMovesInOneDirectionInSmallParts() {
        for (from, to) in [(0.5, 0.5625), (0.5625, 0.5)] {
            let ease = BrightnessEase(from: from, to: to, at: 0, over: 1)
            let levels = (0 ... 60).map { ease.level(at: Double($0) / 60) }
            for (old, new) in zip(levels, levels.dropFirst()) {
                XCTAssertGreaterThan((new - old) * (to - from), 0)
                XCTAssertLessThan(abs(new - old), 0.0025)
            }
        }
    }

    /// While the room changes, a new target comes up to 20 times a second, and the ease starts again each time.
    func testKeepsUpWhenStartedAgainAllTheTime() {
        var level = 0.5
        for count in 0 ..< 40 {
            let start = Double(count) / 20
            level = BrightnessEase(from: level, to: 0.8, at: start, over: 1).level(at: start + 0.05)
        }
        XCTAssertEqual(level, 0.8, accuracy: 0.01)
    }
}
