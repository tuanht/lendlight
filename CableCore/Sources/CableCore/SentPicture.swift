import Foundation

/// A copy of what the other side has: each tile as it was last sent, in the format it was sent in.
/// Not for use by several threads at once.
public final class SentPicture {
    private let grid: TileGrid
    private let bgraStride: Int, cbcrStride: Int
    // One place per format, because a tile in the other format can come from an older picture.
    private let bgra, y, cbcr: UnsafeMutableRawPointer
    /// The format of each tile's copy, or nil when it is not what was last sent.
    private var formats: [PixelFormat?]

    public init(grid: TileGrid) {
        self.grid = grid
        bgraStride = grid.width * 4
        cbcrStride = (grid.width + 1) / 2 * 2
        // Memory that is never written, such as for a format that isn't used, costs nothing.
        bgra = .allocate(byteCount: bgraStride * grid.height, alignment: 64)
        y = .allocate(byteCount: grid.width * grid.height, alignment: 64)
        cbcr = .allocate(byteCount: cbcrStride * ((grid.height + 1) / 2), alignment: 64)
        formats = Array(repeating: nil, count: grid.count)
    }

    deinit {
        [bgra, y, cbcr].forEach { $0.deallocate() }
    }

    /// Returns those of `candidates` that differ from what was sent, and takes them over as sent.
    /// A tile last sent in the other format always counts as changed.
    ///
    /// Candidates that are not in `comparing` count as changed too, without a look at them. They are not
    /// copied, so they also count as changed the next time.
    public func changed(in pixels: PicturePixels, candidates: IndexSet, comparing: IndexSet? = nil) -> IndexSet {
        let compared = comparing.map(candidates.intersection) ?? candidates
        let skipped = candidates.subtracting(compared)
        for tile in skipped { formats[tile] = nil }
        return compare(compared, with: pixels).union(skipped)
    }

    private func compare(_ candidates: IndexSet, with pixels: PicturePixels) -> IndexSet {
        let tiles = Array(candidates)
        let isChanged = [Bool](unsafeUninitializedCapacity: tiles.count) { buffer, count in
            // Each thread writes only its own places.
            nonisolated(unsafe) let places = buffer.baseAddress!
            forEachInParallel(tiles.count, atATime: 80) { i in
                (places + i).initialize(to: self.update(tiles[i], from: pixels))
            }
            count = tiles.count
        }
        var changed = IndexSet()
        for (tile, isChanged) in zip(tiles, isChanged) where isChanged {
            changed.insert(tile)
            formats[tile] = pixels.format
        }
        return changed
    }

    /// What the receiver should have. Tiles come from `current` where it has their format, so that a
    /// change that was missed shows up, and otherwise from the copy. Only when no tile was ever skipped.
    public func hash(current: PicturePixels) -> Data {
        PictureChecksum.hash(grid: grid) { tile in
            guard let format = formats[tile], format != current.format else { return current }
            return copy(format)
        }
    }

    private func copy(_ format: PixelFormat) -> PicturePixels {
        switch format {
        case .bgr24: return .bgra(bgra, stride: bgraStride)
        case .nv12: return .nv12(NV12Planes(y: y, yStride: grid.width, cbcr: cbcr, cbcrStride: cbcrStride))
        }
    }

    /// Returns whether the tile had to be copied.
    private func update(_ tile: Int, from pixels: PicturePixels) -> Bool {
        let rect = grid.rect(tile), isKnown = formats[tile] == pixels.format
        switch pixels {
        case .bgra(let source, let stride):
            return updateRows(from: source + rect.y * stride + rect.x * 4, stride: stride,
                              to: bgra + rect.y * bgraStride + rect.x * 4, stride: bgraStride,
                              width: rect.width * 4, rows: rect.height, isKnown: isKnown)
        case .nv12(let planes):
            let luma = updateRows(from: planes.y + rect.y * planes.yStride + rect.x, stride: planes.yStride,
                                  to: y + rect.y * grid.width + rect.x, stride: grid.width,
                                  width: rect.width, rows: rect.height, isKnown: isKnown)
            let chroma = updateRows(from: planes.cbcr + rect.y / 2 * planes.cbcrStride + rect.x, stride: planes.cbcrStride,
                                    to: cbcr + rect.y / 2 * cbcrStride + rect.x, stride: cbcrStride,
                                    width: (rect.width + 1) / 2 * 2, rows: (rect.height + 1) / 2, isKnown: isKnown)
            return luma || chroma
        }
    }

    /// Stops comparing at the first difference, so in motion this costs little more than the copy.
    private func updateRows(from source: UnsafeRawPointer, stride: Int, to target: UnsafeMutableRawPointer, stride targetStride: Int,
                            width: Int, rows: Int, isKnown: Bool) -> Bool {
        var first = 0
        if isKnown {
            while first < rows, memcmp(source + first * stride, target + first * targetStride, width) == 0 { first += 1 }
        }
        for row in first ..< rows { memcpy(target + row * targetStride, source + row * stride, width) }
        return first < rows
    }
}
