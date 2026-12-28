import XCTest
import CableCore

final class PanelTests: XCTestCase {
    private func mode(_ width: Int, _ height: Int, _ flags: UInt32) -> Panel.Mode {
        Panel.Mode(pixelWidth: width, pixelHeight: height, ioFlags: flags)
    }

    /// The modes of an iMac 5K with a Radeon Pro 570X on macOS 15.8.3, where none is marked as native.
    func testDefaultModeCountsWhenNoneIsNative() {
        let modes = [mode(6400, 3600, 3), mode(5760, 3240, 3), mode(5120, 2880, 3), mode(5120, 2880, 7)]
        XCTAssertEqual(Panel.mode(in: modes), mode(5120, 2880, 7))
    }

    func testNativeModeGoesBeforeTheDefaultOne() {
        let modes = [mode(2880, 1800, 7), mode(3024, 1964, 0x0200_0003)]
        XCTAssertEqual(Panel.mode(in: modes), mode(3024, 1964, 0x0200_0003))
    }

    func testUnknownWithoutEitherFlag() {
        XCTAssertNil(Panel.mode(in: [mode(5120, 2880, 3)]))
    }
}
