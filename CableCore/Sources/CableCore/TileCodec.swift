import Accelerate
import Compression
import Foundation

public struct EncodedTile: Equatable, Sendable {
    public let index: UInt32
    /// After decoding a packet, a slice of its payload, so its indices don't start at 0.
    public let bytes: Data
    /// Not sent: a tile is compressed exactly when it is smaller than its raw size.
    public let isCompressed: Bool

    public init(index: UInt32, bytes: Data, isCompressed: Bool) {
        self.index = index
        self.bytes = bytes
        self.isCompressed = isCompressed
    }

    /// Hands over the raw bytes, decompressed if needed. Throws before that unless they are exactly `count`.
    func withRawBytes(count: Int, _ body: (UnsafeRawPointer) -> Void) throws {
        try bytes.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { throw WireError.malformed }
            guard isCompressed else {
                guard bytes.count == count else { throw WireError.malformed }
                return body(source)
            }
            // Decompressed aside first, so that bad input never leaves a partly written tile.
            // The extra byte tells output that is too long from output that fits exactly.
            try withUnsafeTemporaryAllocation(byteCount: count + 1, alignment: 16) { raw in
                let size = compression_decode_buffer(
                    raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count + 1,
                    source.assumingMemoryBound(to: UInt8.self), bytes.count,
                    nil, COMPRESSION_LZ4_RAW)
                guard size == count else { throw WireError.malformed }
                body(raw.baseAddress!)
            }
        }
    }
}

/// Lossless BGR24 tiles. Every call has its own buffers, so any number of threads may use it at once.
public enum TileCodec {
    // vImage names these RGB, but they only drop or append the fourth byte, so BGR order survives.
    // The callers already run one tile per thread, so vImage must not split a tile further.
    private static let vImageFlags = vImage_Flags(kvImageDoNotTile)

    public static func encode(bgra: UnsafeRawPointer, stride: Int, rect: PixelRect, index: Int) -> EncodedTile {
        let rawSize = PixelFormat.bgr24.rawSize(width: rect.width, height: rect.height)
        // LZ4 is worth its decoding time only when it saves at least 10%.
        let limit = rawSize * 9 / 10
        let scratchSize = compression_encode_scratch_buffer_size(COMPRESSION_LZ4_RAW)
        return withUnsafeTemporaryAllocation(byteCount: scratchSize + rawSize + limit, alignment: 16) { buffer in
            // First, because it is the only part that needs the alignment.
            let scratch = buffer.baseAddress!
            let raw = scratch + scratchSize
            let compressed = raw + rawSize
            pack(bgra: bgra, stride: stride, rect: rect, to: raw)

            // Returns 0 when the result does not fit in the limit.
            let size = compression_encode_buffer(
                compressed.assumingMemoryBound(to: UInt8.self), limit,
                raw.assumingMemoryBound(to: UInt8.self), rawSize,
                scratch, COMPRESSION_LZ4_RAW)
            let bytes = size > 0 ? Data(bytes: compressed, count: size) : Data(bytes: raw, count: rawSize)
            return EncodedTile(index: UInt32(index), bytes: bytes, isCompressed: size > 0)
        }
    }

    /// Writes the raw bytes of a tile: without alpha and without gaps.
    static func pack(bgra: UnsafeRawPointer, stride: Int, rect: PixelRect, to raw: UnsafeMutableRawPointer) {
        var source = image(of: UnsafeMutableRawPointer(mutating: bgra), stride: stride, rect: rect)
        var packed = vImage_Buffer(data: raw, height: source.height, width: source.width, rowBytes: rect.width * 3)
        let error = vImageConvert_RGBA8888toRGB888(&source, &packed, vImageFlags)
        precondition(error == kvImageNoError, "cannot drop alpha")
    }

    /// Writes nothing to `bgra` when it throws. It checks the tile's bytes, but trusts `rect` and
    /// `stride`: the caller makes sure that `rect` lies inside the picture at `bgra`.
    public static func decode(_ tile: EncodedTile, rect: PixelRect,
                              into bgra: UnsafeMutableRawPointer, stride: Int) throws {
        let rawSize = PixelFormat.bgr24.rawSize(width: rect.width, height: rect.height)
        func write(_ raw: UnsafeRawPointer) {
            var packed = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: raw),
                                       height: vImagePixelCount(rect.height), width: vImagePixelCount(rect.width),
                                       rowBytes: rect.width * 3)
            var destination = image(of: bgra, stride: stride, rect: rect)
            let error = vImageConvert_RGB888toRGBA8888(&packed, nil, 255, &destination, false, vImageFlags)
            precondition(error == kvImageNoError, "cannot add alpha")
        }

        try tile.withRawBytes(count: rawSize, write)
    }

    private static func image(of bgra: UnsafeMutableRawPointer, stride: Int, rect: PixelRect) -> vImage_Buffer {
        vImage_Buffer(data: bgra + rect.y * stride + rect.x * 4,
                      height: vImagePixelCount(rect.height), width: vImagePixelCount(rect.width), rowBytes: stride)
    }
}
