import CryptoKit
import Foundation

/// A debugging aid, the payload of one `status` message: the picture as the receiver should have it
/// after frame `number`. The layout is in docs/PROTOCOL.md.
public struct PictureChecksum: Equatable, Sendable {
    private static let kind: UInt32 = 1
    private static let hashSize = 32

    public let number: UInt32
    public let hash: Data

    public init(number: UInt32, hash: Data) {
        precondition(hash.count == Self.hashSize)
        self.number = number
        self.hash = hash
    }

    public func encoded() -> Data {
        var data = Data()
        for value in [Self.kind, number] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data + hash
    }

    /// Returns nil for a status of another kind.
    public init?(decoding data: Data) throws {
        guard data.count >= 4 else { throw WireError.malformed }
        func get(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        guard get(0) == Self.kind else { return nil }
        guard data.count == 8 + Self.hashSize else { throw WireError.malformed }
        number = get(4)
        hash = Data(data.suffix(Self.hashSize))
    }

    /// SHA-256 over the raw bytes of all tiles in the order of their numbers. `pixels` says for each
    /// tile where it lies and in which format.
    public static func hash(grid: TileGrid, pixels: (Int) -> PicturePixels) -> Data {
        var hash = SHA256()
        withUnsafeTemporaryAllocation(byteCount: PixelFormat.bgr24.rawSize(width: grid.tileSize, height: grid.tileSize),
                                      alignment: 16) { raw in
            for tile in 0 ..< grid.count {
                let rect = grid.rect(tile), pixels = pixels(tile)
                pixels.writeRaw(rect, to: raw.baseAddress!)
                let size = pixels.format.rawSize(width: rect.width, height: rect.height)
                hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: raw[..<size]))
            }
        }
        return Data(hash.finalize())
    }
}
