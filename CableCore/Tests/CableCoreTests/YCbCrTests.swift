import XCTest
import CableCore

final class YCbCrTests: XCTestCase {
    func testGrayStaysGray() {
        for y in UInt8.min ... .max {
            XCTAssertEqual(YCbCr.rgb(y: y, cb: 128, cr: 128), SIMD3(y, y, y))
        }
    }

    func testPureRed() {
        let red = YCbCr.rgb(y: 54, cb: 99, cr: 255)
        XCTAssertGreaterThanOrEqual(red.x, 253)
        XCTAssertLessThanOrEqual(red.y, 3)
        XCTAssertLessThanOrEqual(red.z, 3)
    }

    /// Against the BT.709 definition: Y is 0.2126 R + 0.7152 G + 0.0722 B, and Cb and Cr are B - Y and
    /// R - Y, scaled so that they span one full range.
    func testColorsSurviveTheWayThere() {
        for r in stride(from: 0.0, through: 255, by: 51) {
            for g in stride(from: 0.0, through: 255, by: 51) {
                for b in stride(from: 0.0, through: 255, by: 51) {
                    let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    func byte(_ value: Double) -> UInt8 { UInt8(min(max(value.rounded(), 0), 255)) }
                    let rgb = YCbCr.rgb(y: byte(y), cb: byte((b - y) / 1.8556 + 128), cr: byte((r - y) / 1.5748 + 128))
                    XCTAssertEqual(Double(rgb.x), r, accuracy: 2)
                    XCTAssertEqual(Double(rgb.y), g, accuracy: 2)
                    XCTAssertEqual(Double(rgb.z), b, accuracy: 2)
                }
            }
        }
    }
}
