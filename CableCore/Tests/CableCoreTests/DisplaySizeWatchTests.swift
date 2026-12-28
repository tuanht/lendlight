import CableCore
import XCTest

final class DisplaySizeWatchTests: XCTestCase {
    private static let moreSpace = DisplaySize(width: 3200, height: 1800)

    private func retina(_ size: DisplaySize) -> ShownSize {
        ShownSize(points: PixelSize(width: size.width, height: size.height),
                  pixels: PixelSize(width: size.pixelWidth, height: size.pixelHeight))
    }

    /// The virtual display is 7, next to the built-in one.
    private func look(_ size: DisplaySize?, screens: [UInt32: UInt32] = [1: 0, 7: 0]) -> DisplaySizeWatch.Look {
        .init(size: size.map(retina), screens: screens)
    }

    /// The default is captured, and the 5 seconds are over.
    private func settled() -> DisplaySizeWatch {
        var w = DisplaySizeWatch(saved: nil, offered: DisplaySizes.all, at: 0)
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 0.1), [.capture(retina(DisplaySizes.standard))])
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 5.1), [])
        XCTAssertNil(w.nextLook)
        return w
    }

    // MARK: When to look

    func testLooksOnceASecondWhileItSettlesAndOnceAfter() throws {
        var w = DisplaySizeWatch(saved: nil, offered: DisplaySizes.all, at: 0), times: [TimeInterval] = []
        while let time = w.nextLook, times.count < 20 {
            times.append(time)
            _ = w.looked(look(DisplaySizes.standard), at: time)
        }
        XCTAssertEqual(times.count, 6)
        for (time, expected) in zip(times, [0.1, 1.1, 2.1, 3.1, 4.1, 5.1]) { XCTAssertEqual(time, expected, accuracy: 0.001) }
    }

    /// Without the look after the 5 seconds, a size that refuses to change would never be captured.
    func testGivesInWithTheLookAfterwards() {
        var w = DisplaySizeWatch(saved: Self.moreSpace, offered: DisplaySizes.all, at: 0), commands: [DisplaySizePolicy.Command] = []
        while let time = w.nextLook, time < 20 { commands += w.looked(look(DisplaySizes.standard), at: time) }
        XCTAssertEqual(commands, Array(repeating: .select(Self.moreSpace), count: 5) + [.capture(retina(DisplaySizes.standard))])
    }

    func testWaitsForTheEndOfAReconfiguration() throws {
        var w = settled()
        w.reconfigured(isBeginning: true, at: 10)
        w.reconfigured(isBeginning: true, at: 10.1)
        XCTAssertGreaterThan(try XCTUnwrap(w.nextLook), 12)
        w.reconfigured(isBeginning: false, at: 10.5)
        w.reconfigured(isBeginning: false, at: 10.51)
        XCTAssertEqual(try XCTUnwrap(w.nextLook), 10.61, accuracy: 0.001, "a moment after the last one")
        XCTAssertEqual(w.looked(look(Self.moreSpace), at: 10.61), [.capture(retina(Self.moreSpace)), .save(Self.moreSpace)])
        XCTAssertNil(w.nextLook)
    }

    func testAMissingEndHoldsUpNothingForGood() {
        var w = settled()
        w.reconfigured(isBeginning: true, at: 10)
        XCTAssertEqual(w.nextLook, 13)
        _ = w.looked(look(DisplaySizes.standard), at: 13)
        XCTAssertNil(w.nextLook)
    }

    // MARK: Disturbances

    func testAnotherScreenOrItsMirroringIsADisturbance() {
        for screens in [[1: 0, 2: 0, 7: 0], [7: 0], [1: 7, 7: 0]] as [[UInt32: UInt32]] {
            var w = settled()
            XCTAssertEqual(w.looked(look(Self.moreSpace, screens: screens), at: 10), [.select(DisplaySizes.standard)], "\(screens)")
            XCTAssertNotNil(w.nextLook)
        }
    }

    /// macOS can change the size while the screens sleep, and say so before it reports that they woke.
    func testASizeChangedDuringSleepIsNoPick() throws {
        var w = settled()
        w.slept()
        w.reconfigured(isBeginning: false, at: 20)
        XCTAssertNil(w.nextLook)
        XCTAssertEqual(w.looked(look(Self.moreSpace), at: 20.1), [])
        w.woke(at: 21)
        XCTAssertEqual(try XCTUnwrap(w.nextLook), 21.1, accuracy: 0.001)
        XCTAssertEqual(w.looked(look(Self.moreSpace), at: 21.1), [.select(DisplaySizes.standard)])
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 21.3), [.capture(retina(DisplaySizes.standard))])
    }

    // MARK: Capturing again

    /// The capture ended with the sleep, and the new one waits for this.
    func testTheSameSizeIsCapturedAgainAfterSleep() {
        var w = settled()
        w.slept()
        w.woke(at: 20)
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 20.1), [.capture(retina(DisplaySizes.standard))])
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 21.1), [])
    }

    /// Also when it is one that the policy only gave in to.
    func testASizeItGaveInToIsCapturedAgainAfterSleep() {
        var w = DisplaySizeWatch(saved: Self.moreSpace, offered: DisplaySizes.all, at: 0)
        while let time = w.nextLook, time < 9 { _ = w.looked(look(DisplaySizes.standard), at: time) }
        w.slept()
        w.woke(at: 20)
        var commands: [DisplaySizePolicy.Command] = []
        while let time = w.nextLook, time < 40 { commands += w.looked(look(DisplaySizes.standard), at: time) }
        XCTAssertEqual(commands.last, .capture(retina(DisplaySizes.standard)))
        XCTAssertEqual(commands.filter { $0 == commands.last }.count, 1)
    }

    /// Meanwhile, macOS scaled the picture, and what it listed as changed then may not be all.
    func testTheSameSizeIsCapturedAgainAfterAnother() {
        var w = settled()
        let screens: [UInt32: UInt32] = [1: 0, 2: 0, 7: 0]
        _ = w.looked(look(Self.moreSpace, screens: screens), at: 10)
        XCTAssertEqual(w.looked(look(DisplaySizes.standard, screens: screens), at: 10.2), [.capture(retina(DisplaySizes.standard))])
        XCTAssertEqual(w.looked(look(DisplaySizes.standard, screens: screens), at: 11), [])
    }

    func testADisplayWithoutASizeIsLookedAtAgain() {
        var w = DisplaySizeWatch(saved: nil, offered: DisplaySizes.all, at: 0)
        XCTAssertEqual(w.looked(look(nil), at: 0.1), [])
        XCTAssertNotNil(w.nextLook)
        XCTAssertEqual(w.looked(look(DisplaySizes.standard), at: 1.1), [.capture(retina(DisplaySizes.standard))])
    }

    /// The capture may fail for a while after one.
    func testSaysWhenItWasDisturbedLast() {
        var w = settled()
        XCTAssertEqual(w.disturbedAt, 0.1)
        _ = w.looked(look(Self.moreSpace), at: 10)
        XCTAssertEqual(w.disturbedAt, 0.1, "a pick is none")
        _ = w.looked(look(Self.moreSpace, screens: [7: 0]), at: 20)
        XCTAssertEqual(w.disturbedAt, 20)
    }
}
