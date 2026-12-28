import CryptoKit
import XCTest
import CableCore

/// A small picture in both formats, 3 x 2 tiles with odd sides: 150 x 101 pixels.
private final class Picture {
    static let grid = TileGrid(width: 150, height: 101)
    static let all = IndexSet(integersIn: 0 ..< grid.count)
    let bgraStride = 150 * 4 + 24, yStride = 160, cbcrStride = 152
    let bgra: UnsafeMutableRawPointer, y: UnsafeMutableRawPointer, cbcr: UnsafeMutableRawPointer

    init(seed: UInt64 = 1) {
        var random = SeededGenerator(state: seed)
        func noise(_ count: Int) -> UnsafeMutableRawPointer {
            let bytes = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
            for i in 0 ..< count { bytes.storeBytes(of: .random(in: .min ... .max, using: &random), toByteOffset: i, as: UInt8.self) }
            return bytes
        }
        bgra = noise(bgraStride * 101)
        y = noise(yStride * 101)
        cbcr = noise(cbcrStride * 51)
    }

    deinit { [bgra, y, cbcr].forEach { $0.deallocate() } }

    var full: PicturePixels { .bgra(bgra, stride: bgraStride) }
    var reduced: PicturePixels { .nv12(NV12Planes(y: y, yStride: yStride, cbcr: cbcr, cbcrStride: cbcrStride)) }

    func change(_ bytes: UnsafeMutableRawPointer, at offset: Int) {
        bytes.storeBytes(of: ~bytes.load(fromByteOffset: offset, as: UInt8.self), toByteOffset: offset, as: UInt8.self)
    }
}

final class SentPictureTests: XCTestCase {
    private let grid = Picture.grid, all = Picture.all

    func testFirstPictureChangesEverywhere() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), all)
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [])
    }

    func testOnlyCandidatesAreLookedAt() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        XCTAssertEqual(sent.changed(in: picture.full, candidates: [1, 4]), [1, 4])
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [0, 2, 3, 5])
    }

    /// The first and the last byte of each tile, and none of the padding.
    func testOneByteIsEnough() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        _ = sent.changed(in: picture.full, candidates: all)
        for tile in all {
            let rect = grid.rect(tile)
            for (x, y) in [(rect.x, rect.y), (rect.x + rect.width - 1, rect.y + rect.height - 1)] {
                picture.change(picture.bgra, at: y * picture.bgraStride + x * 4 + 2)
                XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [tile])
            }
        }
        picture.change(picture.bgra, at: 150 * 4)
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [])
    }

    func testChangesInEitherPlaneCount() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all), all)
        picture.change(picture.y, at: 100 * picture.yStride + 149)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all), [5])
        picture.change(picture.cbcr, at: 50 * picture.cbcrStride + 149)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all), [5])
        picture.change(picture.cbcr, at: 0)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all), [0])
    }

    func testOtherFormatAlwaysCountsAsChanged() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        _ = sent.changed(in: picture.full, candidates: all)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: [2, 3]), [2, 3])
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [2, 3], "though the full color is the same as before")
        XCTAssertEqual(sent.changed(in: picture.full, candidates: all), [])
    }

    /// Tile 1 was copied before it changed. Going back to that old picture must not make it look unchanged.
    func testSkippedTilesCountAsChangedNextTime() {
        let old = Picture(seed: 1), new = Picture(seed: 2), sent = SentPicture(grid: grid)
        _ = sent.changed(in: old.full, candidates: all)
        XCTAssertEqual(sent.changed(in: new.full, candidates: [0, 1, 2], comparing: [0]), [0, 1, 2])
        XCTAssertEqual(sent.changed(in: old.full, candidates: all), [0, 1, 2])
        XCTAssertEqual(sent.changed(in: old.full, candidates: all), [], "compares again")
    }

    func testComparedTilesAreStillDroppedWhileOthersAreSkipped() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        _ = sent.changed(in: picture.reduced, candidates: all)
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all, comparing: [0, 3]), [1, 2, 4, 5])
        XCTAssertEqual(sent.changed(in: picture.reduced, candidates: all), [1, 2, 4, 5])
    }

    /// Plays motion, calm and format changes, and keeps what the other side would have. It has to be the
    /// current picture after each frame, whichever tiles are compared.
    func testNoChangeIsEverLost() {
        var random = SeededGenerator(state: 5)
        let pictures = [Picture(seed: 1), Picture(seed: 2), Picture(seed: 3)], sent = SentPicture(grid: grid)
        var shown = Array(repeating: 0, count: grid.count), received = shown.map { _ in (picture: -1, isFull: true) }
        var skipped = 0, dropped = 0
        for frame in 0 ..< 3000 {
            let isFull = frame / 50 % 2 == 0, isMoving = frame / 20 % 2 == 0
            let isNewFormat = frame % 50 == 0
            for tile in all where isMoving || Int.random(in: 0 ..< 4, using: &random) == 0 {
                shown[tile] = Int.random(in: 0 ..< 3, using: &random)
            }
            // Every tile is a candidate, but each comes from its own picture, so ask for them picture by picture.
            for (i, picture) in pictures.enumerated() {
                let tiles = all.filteredIndexSet { shown[$0] == i }
                let compared = isMoving && !isNewFormat ? tiles.filteredIndexSet { $0 % 3 == 0 } : tiles
                skipped += tiles.count - compared.count
                let changed = sent.changed(in: isFull ? picture.full : picture.reduced, candidates: tiles, comparing: compared)
                dropped += tiles.count - changed.count
                for tile in changed { received[tile] = (i, isFull) }
            }
            XCTAssertEqual(received.map(\.picture), shown, "frame \(frame)")
            XCTAssert(received.allSatisfy { $0.isFull == isFull })
        }
        XCTAssertGreaterThan(skipped, 1000)
        XCTAssertGreaterThan(dropped, 1000)
    }

    /// The hash covers each tile in the format it was last sent in, from the picture it was sent from.
    func testHashOfMixedFormats() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        _ = sent.changed(in: picture.full, candidates: all)
        _ = sent.changed(in: picture.reduced, candidates: [2, 3])
        var expected = SHA256()
        for tile in all {
            let pixels = [2, 3].contains(tile) ? picture.reduced : picture.full
            let packet = FramePacket.encodedRaw(number: 1, captureNanos: 0, grid: grid, isKeyframe: false, continues: false,
                                                pixels: pixels, tiles: [tile])
            expected.update(data: packet.dropFirst(28 + 8))
        }
        XCTAssertEqual(sent.hash(current: picture.reduced), Data(expected.finalize()))
        XCTAssertEqual(sent.hash(current: picture.full), Data(expected.finalize()))
    }

    /// A tile that changed without being reported has to show up as a mismatch.
    func testHashTakesTheCurrentPictureWherePossible() {
        let picture = Picture(), sent = SentPicture(grid: grid)
        _ = sent.changed(in: picture.full, candidates: all)
        let before = sent.hash(current: picture.full)
        picture.change(picture.bgra, at: 0)
        XCTAssertNotEqual(sent.hash(current: picture.full), before)
    }

    func testRawPacketIsTheSameAsOneOfTiles() throws {
        let picture = Picture()
        for (tiles, isKeyframe, continues) in [(all, true, false), (IndexSet([0, 2, 5]), false, true), ([], false, false)] {
            guard case .nv12(let planes) = picture.reduced else { return XCTFail() }
            let packet = FramePacket(number: 7, captureNanos: 99, width: 150, height: 101, format: .nv12,
                                     isKeyframe: isKeyframe, continues: continues,
                                     tiles: tiles.map { NV12Tile.encode(planes, rect: grid.rect($0), index: $0) })
            let raw = FramePacket.encodedRaw(number: 7, captureNanos: 99, grid: grid, isKeyframe: isKeyframe, continues: continues,
                                             pixels: picture.reduced, tiles: tiles)
            XCTAssertEqual(raw, packet.encoded())
            XCTAssertEqual(try FramePacket(decoding: raw).tiles, packet.tiles)
        }
    }
}
