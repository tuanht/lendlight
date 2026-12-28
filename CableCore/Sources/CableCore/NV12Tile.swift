import Foundation

/// A picture in NV12: a plane of Y, and one of Cb, Cr pairs for every 2 x 2 pixels.
public struct NV12Planes: @unchecked Sendable {
    public let y: UnsafeRawPointer
    public let yStride: Int
    public let cbcr: UnsafeRawPointer
    public let cbcrStride: Int

    public init(y: UnsafeRawPointer, yStride: Int, cbcr: UnsafeRawPointer, cbcrStride: Int) {
        self.y = y
        self.yStride = yStride
        self.cbcr = cbcr
        self.cbcrStride = cbcrStride
    }
}

/// NV12 tiles: the Y rows, then the CbCr rows. A tile starts on a multiple of 64, so its chroma
/// always starts on a whole pair. Any number of threads may use this at once.
public enum NV12Tile {
    /// Always raw. Video rarely compresses, and trying costs more time than the cable needs for the rest.
    public static func encode(_ planes: NV12Planes, rect: PixelRect, index: Int) -> EncodedTile {
        var bytes = Data(count: PixelFormat.nv12.rawSize(width: rect.width, height: rect.height))
        bytes.withUnsafeMutableBytes { write(planes, rect: rect, to: $0.baseAddress!) }
        return EncodedTile(index: UInt32(index), bytes: bytes, isCompressed: false)
    }

    /// Writes the raw bytes of a tile, without gaps.
    static func write(_ planes: NV12Planes, rect: PixelRect, to raw: UnsafeMutableRawPointer) {
        let part = Parts(rect)
        copyRows(from: planes.y + rect.y * planes.yStride + rect.x, stride: planes.yStride,
                 to: raw, stride: rect.width, width: rect.width, rows: rect.height)
        copyRows(from: planes.cbcr + part.chromaY * planes.cbcrStride + rect.x, stride: planes.cbcrStride,
                 to: raw + part.lumaSize, stride: part.chromaWidth, width: part.chromaWidth, rows: part.chromaRows)
    }

    public static func decode(_ tile: EncodedTile, rect: PixelRect) throws -> (y: Data, cbcr: Data) {
        let part = Parts(rect)
        var y = Data(count: part.lumaSize), cbcr = Data(count: part.chromaWidth * part.chromaRows)
        let atOrigin = PixelRect(x: 0, y: 0, width: rect.width, height: rect.height)
        try y.withUnsafeMutableBytes { y in
            try cbcr.withUnsafeMutableBytes { cbcr in
                try decode(tile, rect: atOrigin, intoY: y.baseAddress!, yStride: rect.width,
                           cbcr: cbcr.baseAddress!, cbcrStride: part.chromaWidth)
            }
        }
        return (y, cbcr)
    }

    /// Writes the tile to its place in two planes, and nothing when it throws. It checks the tile's
    /// bytes, but trusts `rect` and the strides, like `TileCodec.decode`.
    public static func decode(_ tile: EncodedTile, rect: PixelRect, intoY y: UnsafeMutableRawPointer, yStride: Int,
                              cbcr: UnsafeMutableRawPointer, cbcrStride: Int) throws {
        let part = Parts(rect)
        try tile.withRawBytes(count: PixelFormat.nv12.rawSize(width: rect.width, height: rect.height)) { raw in
            copyRows(from: raw, stride: rect.width,
                     to: y + rect.y * yStride + rect.x, stride: yStride, width: rect.width, rows: rect.height)
            copyRows(from: raw + part.lumaSize, stride: part.chromaWidth,
                     to: cbcr + part.chromaY * cbcrStride + rect.x, stride: cbcrStride,
                     width: part.chromaWidth, rows: part.chromaRows)
        }
    }

    /// Where the chroma of a tile lies. `chromaWidth` counts bytes, two for each pair.
    private struct Parts {
        let lumaSize, chromaY, chromaWidth, chromaRows: Int

        init(_ rect: PixelRect) {
            assert(rect.x.isMultiple(of: 2) && rect.y.isMultiple(of: 2), "the chroma would not line up")
            lumaSize = rect.width * rect.height
            chromaY = rect.y / 2
            chromaWidth = (rect.width + 1) / 2 * 2
            chromaRows = (rect.height + 1) / 2
        }
    }

    private static func copyRows(from source: UnsafeRawPointer, stride: Int, to target: UnsafeMutableRawPointer,
                                 stride targetStride: Int, width: Int, rows: Int) {
        for row in 0 ..< rows { memcpy(target + row * targetStride, source + row * stride, width) }
    }
}
