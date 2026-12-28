import CryptoKit
import XCTest
import CableCore

final class PictureTests: XCTestCase {
    func testChecksumLayoutIsTheDocumentedOne() throws {
        let checksum = PictureChecksum(number: 0x0102_0304, hash: Data(repeating: 0xAB, count: 32))
        let bytes = Data([1, 0, 0, 0, 4, 3, 2, 1]) + Data(repeating: 0xAB, count: 32)
        XCTAssertEqual(checksum.encoded(), bytes)
        XCTAssertEqual(try PictureChecksum(decoding: (Data([9]) + bytes).dropFirst()), checksum)
        XCTAssertNil(try PictureChecksum(decoding: Data([2, 0, 0, 0, 7])), "a status of another kind")
        for bad in [Data(), bytes.prefix(3), bytes.dropLast(), bytes + [0]] {
            XCTAssertThrowsError(try PictureChecksum(decoding: bad))
        }
    }

    func testHashCoversColorsOnly() {
        // 2 x 2 pixels with alpha, and one more pixel of padding per row.
        let bgra: [UInt8] = [1, 2, 3, 77, 4, 5, 6, 78, 99, 99, 99, 99,
                             7, 8, 9, 79, 10, 11, 12, 80, 98, 98, 98, 98]
        let hash = bgra.withUnsafeBytes {
            PictureChecksum.hash(bgra: $0.baseAddress!, stride: 12, width: 2, height: 2)
        }
        XCTAssertEqual(hash, Data(SHA256.hash(data: Data(1 ... 12))))
    }

    func testAckHoldsTheFrameNumber() throws {
        let ack = Message.ack(0x0102_0304)
        XCTAssertEqual(ack.encoded(), Data([4, 0, 0, 0, 6, 0, 0, 0, 4, 3, 2, 1]))
        XCTAssertEqual(try ack.acknowledgedFrame(), 0x0102_0304)
        XCTAssertThrowsError(try Message(type: .ack, payload: Data(count: 5)).acknowledgedFrame())
    }

    func testLargestFrameFitsIntoAMessage() {
        let size = FramePacket.maxEncodedSize(width: 5120, height: 2880, format: .bgr24)
        XCTAssertEqual(size, 28 + 3600 * 8 + 5120 * 2880 * 3)
        XCTAssertLessThanOrEqual(size, MessageDecoder.maxPayload)
    }

    func testLinePattern() {
        let pixels = LinePattern.bgra(width: 16, height: 12)
        func at(_ x: Int, _ y: Int) -> UInt32 { UInt32(littleEndian: pixels[y * 16 + x]) }
        for (x, y) in [(0, 5), (15, 5), (5, 0), (5, 11)] { XCTAssertEqual(at(x, y), 0xFFFF_0000) }
        XCTAssertEqual(at(1, 5), 0xFF00_FF00)
        XCTAssertEqual(at(13, 5), 0xFF00_00FF)
        XCTAssertEqual([at(4, 5), at(5, 5), at(4, 6), at(5, 6)], [0xFF00_0000, .max, 0xFF00_0000, .max])
        XCTAssertEqual([at(8, 4), at(8, 5), at(9, 4), at(9, 5)], [0xFF00_0000, .max, 0xFF00_0000, .max])
    }

    func testDurations() {
        var times = Durations()
        XCTAssertEqual(times.text, "-")
        for end in [3, 1, 9] as [UInt64] { times.add(from: 0, to: end * 1_000_000) }
        XCTAssertEqual(times.text, "3.0 / 9.0 ms")
    }
}
