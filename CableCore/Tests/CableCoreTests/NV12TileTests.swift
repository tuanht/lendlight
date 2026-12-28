import XCTest
import CableCore

/// Random planes with random padding after each row.
private struct Planes {
    let yStride: Int, cbcrStride: Int
    var y: [UInt8], cbcr: [UInt8]

    init(width: Int, height: Int, padding: Int = 0, seed: UInt64) {
        var random = SeededGenerator(state: seed)
        yStride = width + padding
        cbcrStride = (width + 1) / 2 * 2 + padding
        y = (0 ..< yStride * height).map { _ in .random(in: .min ... .max, using: &random) }
        cbcr = (0 ..< cbcrStride * ((height + 1) / 2)).map { _ in .random(in: .min ... .max, using: &random) }
    }

    func encode(_ rect: PixelRect, index: Int = 0) -> EncodedTile {
        y.withUnsafeBytes { y in
            cbcr.withUnsafeBytes { cbcr in
                NV12Tile.encode(NV12Planes(y: y.baseAddress!, yStride: yStride, cbcr: cbcr.baseAddress!, cbcrStride: cbcrStride),
                                rect: rect, index: index)
            }
        }
    }
}

final class NV12TileTests: XCTestCase {
    private let square = PixelRect(x: 0, y: 0, width: 64, height: 64)

    func testNV12TileSurvivesExactly() throws {
        let planes = Planes(width: 64, height: 64, seed: 1)
        let decoded = try NV12Tile.decode(planes.encode(square), rect: square)
        XCTAssertEqual(decoded.y, Data(planes.y))
        XCTAssertEqual(decoded.cbcr, Data(planes.cbcr))
    }

    func testNV12TileSize() {
        let tile = Planes(width: 64, height: 64, seed: 2).encode(square, index: 7)
        XCTAssertEqual(tile.bytes.count, 6_144)
        XCTAssertFalse(tile.isCompressed)
        XCTAssertEqual(tile.index, 7)
    }

    func testOddSizedTileRoundsChromaUp() throws {
        let rect = PixelRect(x: 0, y: 0, width: 3, height: 3)
        let planes = Planes(width: 3, height: 3, seed: 3)
        let tile = planes.encode(rect)
        XCTAssertEqual(tile.bytes.count, 17)
        XCTAssertEqual(tile.bytes, Data(planes.y + planes.cbcr))
        XCTAssertEqual(try NV12Tile.decode(tile, rect: rect).cbcr.count, 8)
    }

    /// A clipped tile with odd sides, inside a wider picture with padded rows: only its own bytes may change.
    func testTileInsideLargerPicture() throws {
        let rect = TileGrid(width: 101, height: 71).rect(3)
        XCTAssertEqual(rect, PixelRect(x: 64, y: 64, width: 37, height: 7))
        let planes = Planes(width: 101, height: 71, padding: 9, seed: 4)
        let tile = planes.encode(rect)
        XCTAssertEqual(tile.bytes.count, 37 * 7 + 2 * 19 * 4)

        var y = [UInt8](repeating: 9, count: planes.y.count), cbcr = [UInt8](repeating: 9, count: planes.cbcr.count)
        try y.withUnsafeMutableBytes { y in
            try cbcr.withUnsafeMutableBytes { cbcr in
                try NV12Tile.decode(tile, rect: rect, intoY: y.baseAddress!, yStride: planes.yStride,
                                    cbcr: cbcr.baseAddress!, cbcrStride: planes.cbcrStride)
            }
        }
        var expectedY = [UInt8](repeating: 9, count: planes.y.count), expectedCbCr = [UInt8](repeating: 9, count: planes.cbcr.count)
        for row in 64 ..< 71 {
            let start = row * planes.yStride + 64
            expectedY[start ..< start + 37] = planes.y[start ..< start + 37]
        }
        for row in 32 ..< 36 {
            let start = row * planes.cbcrStride + 64
            expectedCbCr[start ..< start + 38] = planes.cbcr[start ..< start + 38]
        }
        XCTAssertEqual(y, expectedY)
        XCTAssertEqual(cbcr, expectedCbCr)
    }

    /// This sender stores every NV12 tile raw, but another one may use LZ4.
    func testCompressedTileIsRead() throws {
        // One LZ4 block by hand: a literal 7, then a match over 6,137 bytes at distance 1, then 5 literals more.
        // 1 + 6_138 + 5 = 6_144. A match length is 4 + 15 + the bytes after it.
        let more = 6_138 - 19
        let block = [0x1F, 7, 1, 0] + [UInt8](repeating: 255, count: more / 255) + [UInt8(more % 255)] + [0x50, 7, 7, 7, 7, 7]
        let decoded = try NV12Tile.decode(EncodedTile(index: 0, bytes: Data(block), isCompressed: true), rect: square)
        XCTAssertEqual(decoded.y, Data(repeating: 7, count: 4_096))
        XCTAssertEqual(decoded.cbcr, Data(repeating: 7, count: 2_048))
    }

    func testBadTileBytesThrow() {
        for tile in [
            EncodedTile(index: 0, bytes: Data(count: 6_143), isCompressed: false),
            EncodedTile(index: 0, bytes: Data(count: 6_145), isCompressed: false),
            EncodedTile(index: 0, bytes: Data(), isCompressed: true),
            EncodedTile(index: 0, bytes: Data(repeating: 0xFF, count: 40), isCompressed: true),
        ] {
            XCTAssertThrowsError(try NV12Tile.decode(tile, rect: square)) { XCTAssertEqual($0 as? WireError, .malformed) }
        }
    }
}
