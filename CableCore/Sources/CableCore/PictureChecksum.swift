import Accelerate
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

    /// SHA-256 over blue, green and red of each pixel, row by row from the top, without padding.
    public static func hash(bgra: UnsafeRawPointer, stride: Int, width: Int, height: Int) -> Data {
        var hash = SHA256()
        withUnsafeTemporaryAllocation(byteCount: width * 3, alignment: 16) { row in
            for y in 0 ..< height {
                var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: bgra + y * stride),
                                           height: 1, width: vImagePixelCount(width), rowBytes: stride)
                var packed = vImage_Buffer(data: row.baseAddress!, height: 1, width: vImagePixelCount(width),
                                           rowBytes: width * 3)
                // vImage names these RGB, but it only drops the fourth byte.
                vImageConvert_RGBA8888toRGB888(&source, &packed, vImage_Flags(kvImageDoNotTile))
                hash.update(bufferPointer: UnsafeRawBufferPointer(row))
            }
        }
        return Data(hash.finalize())
    }
}
