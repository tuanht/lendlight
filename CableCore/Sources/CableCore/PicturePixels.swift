import Foundation

/// Where the pixels of a whole picture lie in memory, in either format. It doesn't keep that memory.
public enum PicturePixels: @unchecked Sendable {
    /// Four bytes for each pixel, of which the last is ignored on the wire.
    case bgra(UnsafeRawPointer, stride: Int)
    case nv12(NV12Planes)

    public var format: PixelFormat {
        switch self {
        case .bgra: return .bgr24
        case .nv12: return .nv12
        }
    }

    /// Writes the raw bytes of a tile as in docs/PROTOCOL.md.
    func writeRaw(_ rect: PixelRect, to raw: UnsafeMutableRawPointer) {
        switch self {
        case .bgra(let bgra, let stride): TileCodec.pack(bgra: bgra, stride: stride, rect: rect, to: raw)
        case .nv12(let planes): NV12Tile.write(planes, rect: rect, to: raw)
        }
    }
}

/// Runs `body` for each number on several cores. Each thread takes `size` numbers at a time.
///
/// Where the work is only copying, take many. Threads on all cores hold up the one that sends or
/// receives, and that costs a frame more time than they save.
public func forEachInParallel(_ count: Int, atATime size: Int, _ body: @Sendable (Int) -> Void) {
    DispatchQueue.concurrentPerform(iterations: (count + size - 1) / size) { part in
        for i in part * size ..< min((part + 1) * size, count) { body(i) }
    }
}
