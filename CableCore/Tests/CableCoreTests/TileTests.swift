import XCTest
import CableCore

/// Seeded, so that a failure can be repeated.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Random colors with alpha 255. Padding after each row is random too.
private func noise(width: Int, height: Int, stride: Int, seed: UInt64) -> [UInt8] {
    var random = SeededGenerator(state: seed)
    var pixels = (0 ..< stride * height).map { _ in UInt8.random(in: .min ... .max, using: &random) }
    for y in 0 ..< height {
        for x in 0 ..< width { pixels[y * stride + x * 4 + 3] = 255 }
    }
    return pixels
}

/// Noise that repeats every 1024 bytes in part, so that LZ4 saves something but not all.
private func partlyCompressible(seed: UInt64) -> [UInt8] {
    var pixels = noise(width: 64, height: 64, stride: 256, seed: seed)
    for row in 32 ..< 64 { pixels[row * 256 ..< (row + 1) * 256] = pixels[row % 4 * 256 ..< (row % 4 + 1) * 256] }
    return pixels
}

private func encode(_ pixels: [UInt8], stride: Int, rect: PixelRect) -> EncodedTile {
    pixels.withUnsafeBytes {
        TileCodec.encode(bgra: $0.baseAddress!, stride: stride, rect: rect, index: 0)
    }
}

private func decode(_ tile: EncodedTile, rect: PixelRect, into pixels: inout [UInt8], stride: Int) throws {
    try pixels.withUnsafeMutableBytes {
        try TileCodec.decode(tile, rect: rect, into: $0.baseAddress!, stride: stride)
    }
}

final class TileTests: XCTestCase {
    private let square = PixelRect(x: 0, y: 0, width: 64, height: 64)

    func testGridFor5K() {
        let g = TileGrid(width: 5120, height: 2880)
        XCTAssertEqual(g.count, 3600)                       // 80 x 45
        XCTAssertEqual(g.tiles(touching: [.init(x: 60, y: 0, width: 8, height: 1)]), IndexSet([0, 1]))
    }

    func testEdgeTilesAreClipped() {
        XCTAssertEqual(TileGrid(width: 100, height: 70).rect(3), .init(x: 64, y: 64, width: 36, height: 6))
    }

    func testEmptyRectsTouchNothing() {
        let g = TileGrid(width: 128, height: 128)
        XCTAssertEqual(g.tiles(touching: [
            .init(x: 10, y: 10, width: 0, height: 5),
            .init(x: 10, y: 10, width: 5, height: 0),
            .init(x: 10, y: 10, width: -5, height: 5),
        ]), IndexSet())
    }

    func testRectsReachingOutsideAreClipped() {
        let g = TileGrid(width: 128, height: 128)
        XCTAssertEqual(g.tiles(touching: [.init(x: -100, y: -100, width: 101, height: 101)]), IndexSet([0]))
        XCTAssertEqual(g.tiles(touching: [.init(x: 127, y: 127, width: 500, height: 500)]), IndexSet([3]))
        XCTAssertEqual(g.tiles(touching: [.init(x: 128, y: 0, width: 10, height: 10)]), IndexSet())
        XCTAssertEqual(g.tiles(touching: [.init(x: -10, y: 0, width: 10, height: 10)]), IndexSet())
    }

    func testRandomTileSurvivesExactly() throws {
        let pixels = noise(width: 64, height: 64, stride: 256, seed: 1)
        var decoded = [UInt8](repeating: 0, count: pixels.count)
        try decode(encode(pixels, stride: 256, rect: square), rect: square, into: &decoded, stride: 256)
        XCTAssertEqual(decoded, pixels)
    }

    /// A clipped tile inside a wider picture: only its own pixels may change.
    func testTileInsideLargerPicture() throws {
        let stride = 100 * 4 + 48
        let rect = TileGrid(width: 100, height: 70).rect(3)
        var source = noise(width: 100, height: 70, stride: stride, seed: 2)
        for y in 0 ..< 70 {
            for x in 0 ..< 100 { source[y * stride + x * 4 + 3] = 7 }   // alpha is not kept
        }
        var decoded = [UInt8](repeating: 9, count: source.count)
        try decode(encode(source, stride: stride, rect: rect), rect: rect, into: &decoded, stride: stride)

        var expected = [UInt8](repeating: 9, count: source.count)
        for y in 64 ..< 70 {
            for x in 64 ..< 100 {
                let at = y * stride + x * 4
                expected[at ..< at + 3] = source[at ..< at + 3]
                expected[at + 3] = 255
            }
        }
        XCTAssertEqual(decoded, expected)
    }

    func testFlatTileIsCompressed() throws {
        let pixels = [UInt8](repeating: 255, count: 64 * 64 * 4)
        let tile = encode(pixels, stride: 256, rect: square)
        XCTAssertTrue(tile.isCompressed)
        XCTAssertLessThan(tile.bytes.count, 12_288)
        var decoded = [UInt8](repeating: 0, count: pixels.count)
        try decode(tile, rect: square, into: &decoded, stride: 256)
        XCTAssertEqual(decoded, pixels)
    }

    func testPartlyCompressibleTileSurvivesExactly() throws {
        let pixels = partlyCompressible(seed: 4)
        let tile = encode(pixels, stride: 256, rect: square)
        XCTAssertTrue(tile.isCompressed)
        XCTAssertGreaterThan(tile.bytes.count, 12_288 / 4)
        var decoded = [UInt8](repeating: 0, count: pixels.count)
        try decode(tile, rect: square, into: &decoded, stride: 256)
        XCTAssertEqual(decoded, pixels)
    }

    func testNoiseTileIsStoredRaw() {
        let tile = encode(noise(width: 64, height: 64, stride: 256, seed: 3), stride: 256, rect: square)
        XCTAssertFalse(tile.isCompressed)
        XCTAssertEqual(tile.bytes.count, 12_288)
    }

    func testBadTileBytesThrowAndLeaveDestinationUntouched() {
        let flat = encode([UInt8](repeating: 1, count: 64 * 64 * 4), stride: 256, rect: square)
        let shorter = PixelRect(x: 0, y: 0, width: 64, height: 63)
        let bad: [(EncodedTile, PixelRect)] = [
            (EncodedTile(index: 0, bytes: flat.bytes.dropLast(3), isCompressed: true), square),  // too little output
            (flat, shorter),                                                                     // too much output
            (EncodedTile(index: 0, bytes: Data(repeating: 0xFF, count: 40), isCompressed: true), square),
            (EncodedTile(index: 0, bytes: Data(), isCompressed: true), square),
            (EncodedTile(index: 0, bytes: Data(count: 12_287), isCompressed: false), square),
            (EncodedTile(index: 0, bytes: Data(count: 12_289), isCompressed: false), square),
        ]
        for (number, (tile, rect)) in bad.enumerated() {
            var decoded = [UInt8](repeating: 9, count: 64 * 64 * 4)
            XCTAssertThrowsError(try decode(tile, rect: rect, into: &decoded, stride: 256), "case \(number)") {
                XCTAssertEqual($0 as? WireError, .malformed)
            }
            XCTAssertTrue(decoded.allSatisfy { $0 == 9 }, "case \(number)")
        }
    }

    func testManyThreadsAtOnce() {
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            let pixels = i.isMultiple(of: 2) ? noise(width: 64, height: 64, stride: 256, seed: UInt64(i))
                : partlyCompressible(seed: UInt64(i))
            var decoded = [UInt8](repeating: 0, count: pixels.count)
            do {
                try decode(encode(pixels, stride: 256, rect: square), rect: square, into: &decoded, stride: 256)
            } catch {
                XCTFail("\(error)")
            }
            XCTAssertEqual(decoded, pixels)
        }
    }
}
