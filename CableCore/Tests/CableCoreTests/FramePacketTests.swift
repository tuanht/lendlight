import XCTest
import CableCore

/// Builds payloads by hand, so that the layout is checked against docs/PROTOCOL.md and not against `encoded()`.
private struct Payload {
    var format: UInt8 = 0
    var flags: UInt8 = 0
    var tileSize: UInt16 = 64
    var width: UInt32 = 128
    var height: UInt32 = 64
    var count: UInt32?
    var entries: [(index: UInt32, size: UInt32)] = [(0, 5)]
    var body: Int?

    var data: Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        put(UInt32(7))
        put(format)
        put(flags)
        put(tileSize)
        put(width)
        put(height)
        put(count ?? UInt32(entries.count))
        put(UInt64(9))
        for entry in entries {
            put(entry.index)
            put(entry.size)
        }
        data.append(Data(repeating: 0xAB, count: body ?? entries.reduce(0) { $0 + Int($1.size) }))
        return data
    }
}

final class FramePacketTests: XCTestCase {
    private func assertMalformed(_ data: Data, _ name: String, line: UInt = #line) {
        XCTAssertThrowsError(try FramePacket(decoding: data), name, line: line) {
            XCTAssertEqual($0 as? WireError, .malformed, name, line: line)
        }
    }

    private let three = FramePacket(
        number: 0x0102_0304, captureNanos: 0x1112_1314_1516_1718, width: 200, height: 64,
        format: .bgr24, isKeyframe: false,
        tiles: [
            EncodedTile(index: 0, bytes: Data([1, 2, 3]), isCompressed: true),
            EncodedTile(index: 1, bytes: Data(repeating: 4, count: 12_288), isCompressed: false),
            EncodedTile(index: 3, bytes: Data(repeating: 5, count: 8 * 64 * 3), isCompressed: false),
        ])

    func testPacketRoundTrip() throws {
        let decoded = try FramePacket(decoding: three.encoded())
        XCTAssertEqual(decoded.number, three.number)
        XCTAssertEqual(decoded.captureNanos, three.captureNanos)
        XCTAssertEqual(decoded.width, three.width)
        XCTAssertEqual(decoded.height, three.height)
        XCTAssertEqual(decoded.format, three.format)
        XCTAssertEqual(decoded.isKeyframe, three.isKeyframe)
        XCTAssertEqual(decoded.tiles, three.tiles)
    }

    func testLayoutIsTheDocumentedOne() throws {
        let packet = FramePacket(number: 7, captureNanos: 9, width: 128, height: 64, format: .bgr24,
                                 isKeyframe: false,
                                 tiles: [EncodedTile(index: 1, bytes: Data(repeating: 0xAB, count: 5),
                                                     isCompressed: true)])
        XCTAssertEqual(packet.encoded(), Payload(entries: [(1, 5)]).data)
    }

    func testEncodingSortsTiles() {
        let reversed = FramePacket(number: three.number, captureNanos: three.captureNanos, width: three.width,
                                   height: three.height, format: three.format, isKeyframe: false,
                                   tiles: three.tiles.reversed())
        XCTAssertEqual(reversed.encoded(), three.encoded())
    }

    func testDecodesASliceOfALargerBuffer() throws {
        let data = Data([0, 0, 0]) + three.encoded()
        XCTAssertEqual(try FramePacket(decoding: data.dropFirst(3)).tiles, three.tiles)
    }

    func testKeyframeAndNV12() throws {
        let raw = Payload(format: 1, flags: 1, width: 65, height: 3, entries: [(0, 319), (1, 6)]).data
        let packet = try FramePacket(decoding: raw)
        XCTAssertEqual(packet.format, .nv12)
        XCTAssertTrue(packet.isKeyframe)
        XCTAssertEqual(packet.tiles.map(\.isCompressed), [true, true])
        // The second tile is 1 x 3: 3 luma bytes and 1 x 2 chroma pairs.
        let edge = try FramePacket(decoding: Payload(format: 1, width: 65, height: 3, entries: [(1, 7)]).data)
        XCTAssertEqual(edge.tiles[0].isCompressed, false)
        assertMalformed(Payload(format: 1, width: 65, height: 3, entries: [(1, 8)]).data, "above NV12 raw size")
    }

    func testPartOfAFrame() throws {
        for (flags, isKeyframe, continues) in [(0, false, false), (1, true, false), (2, false, true), (3, true, true)] {
            let packet = try FramePacket(decoding: Payload(flags: UInt8(flags)).data)
            XCTAssertEqual(packet.isKeyframe, isKeyframe)
            XCTAssertEqual(packet.continues, continues)
            XCTAssertEqual(packet.encoded(), Payload(flags: UInt8(flags)).data)
        }
    }

    func testLargestPictureAndNoTiles() throws {
        let packet = try FramePacket(decoding: Payload(width: 16384, height: 16384, entries: []).data)
        XCTAssertEqual(packet.tiles, [])
    }

    func testPacketWithTileOutsideGridThrows() {
        assertMalformed(Payload(entries: [(2, 5)]).data, "first index past the grid")
        assertMalformed(Payload(entries: [(.max, 5)]).data, "huge index")
    }

    func testPacketWithWrongSizesThrows() {
        let data = three.encoded()
        for length in [0, 1, 27, 28, 35, 51, data.count - 1] {
            assertMalformed(data.prefix(length), "truncated to \(length)")
        }
        assertMalformed(data + [0], "leftover byte")
        assertMalformed(Payload(body: 4).data, "size exceeds payload")
        assertMalformed(Payload(entries: [(0, 0)]).data, "empty tile")
        assertMalformed(Payload(entries: [(0, 12_289)]).data, "above raw size")
        assertMalformed(Payload(width: 65, entries: [(1, 193)]).data, "above clipped raw size")
        assertMalformed(Payload(entries: [(0, .max)], body: 5).data, "huge size")
    }

    func testBadHeaderThrows() {
        assertMalformed(Payload(format: 2).data, "unknown format")
        assertMalformed(Payload(flags: 4).data, "unknown flag")
        assertMalformed(Payload(tileSize: 32).data, "tile size")
        assertMalformed(Payload(width: 0, entries: []).data, "zero width")
        assertMalformed(Payload(height: 0, entries: []).data, "zero height")
        assertMalformed(Payload(width: 16385, entries: []).data, "too wide")
        assertMalformed(Payload(height: 16385, entries: []).data, "too high")
        assertMalformed(Payload(width: .max, height: .max, entries: []).data, "huge picture")
    }

    func testBadTileListThrows() {
        assertMalformed(Payload(count: 3, entries: [(0, 5), (1, 5)]).data, "count above grid")
        assertMalformed(Payload(width: 16384, height: 16384, count: 65536, entries: []).data, "count above payload")
        assertMalformed(Payload(count: .max, entries: []).data, "huge count")
        assertMalformed(Payload(entries: [(0, 5), (0, 5)]).data, "duplicate index")
        assertMalformed(Payload(entries: [(1, 5), (0, 5)]).data, "descending index")
    }
}
