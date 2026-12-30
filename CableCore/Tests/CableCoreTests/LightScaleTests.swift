import CableCore
import XCTest

final class LightScaleTests: XCTestCase {
    /// As macOS 27 lists it on a MacBook Pro with M1 Pro.
    private let macBookPro = LightScale(nits: [0, 4, 6.64, 11.04, 18.35, 30.506, 50.69, 84.24, 140, 164.14, 192.45, 225.65, 264.57,
                                               310.2, 363.71, 426.44, 500])!

    func testTheIMacGivesAsMuchLight() {
        for (macBook, iMac) in [(0.0, 0.0), (0.5, 0.28), (0.5625, 0.32828), (0.75, 0.52914), (1, 1)] {
            XCTAssertEqual(macBookPro.iMacLevel(forMacBook: macBook), iMac, accuracy: 0.0001)
            XCTAssertEqual(macBookPro.macBookLevel(forIMac: iMac), macBook, accuracy: 0.0001)
        }
    }

    func testBetweenTwoListedLevels() {
        XCTAssertEqual(macBookPro.iMacLevel(forMacBook: 0.53125), (140 + 164.14) / 2 / 500, accuracy: 0.0001)
    }

    /// Otherwise a change on the iMac would come back to it as another level.
    func testThereAndBackIsTheSameLevel() {
        for step in 0 ... 1000 {
            let level = Double(step) / 1000
            XCTAssertEqual(macBookPro.iMacLevel(forMacBook: macBookPro.macBookLevel(forIMac: level)), level, accuracy: 0.000001)
        }
    }

    func testNeverOutsideTheSlider() {
        let bright = LightScale(nits: [0, 300, 600])!, dark = LightScale(nits: [2, 200, 400])!
        XCTAssertEqual(bright.iMacLevel(forMacBook: 1), 1)
        XCTAssertEqual(bright.macBookLevel(forIMac: 1), 0.5 + 200.0 / 300 / 2, accuracy: 0.0001)
        XCTAssertEqual(dark.iMacLevel(forMacBook: 1), 0.8, accuracy: 0.0001)
        XCTAssertEqual(dark.macBookLevel(forIMac: 1), 1)
        XCTAssertEqual(dark.macBookLevel(forIMac: 0), 0)
        for level in [-1.0, 2] {
            XCTAssertTrue((0 ... 1).contains(macBookPro.iMacLevel(forMacBook: level)))
            XCTAssertTrue((0 ... 1).contains(macBookPro.macBookLevel(forIMac: level)))
        }
    }

    /// A macOS update can change what it reports.
    func testAnythingElseIsNoScale() {
        for nits in [[], [500], [0, 0], [0, 5, 4], [500, 0], [-1, 500], [0, .nan], [0, .infinity]] {
            XCTAssertNil(LightScale(nits: nits), "\(nits)")
        }
    }
}
