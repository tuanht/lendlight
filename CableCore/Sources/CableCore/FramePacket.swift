import Foundation

/// The numbers are the wire format in docs/PROTOCOL.md.
public enum PixelFormat: UInt8, Sendable {
    case bgr24 = 0, nv12 = 1

    func rawSize(width: Int, height: Int) -> Int {
        switch self {
        case .bgr24: return width * height * 3
        case .nv12: return width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
        }
    }
}

/// The payload of one `frame` message.
public struct FramePacket: Sendable {
    private static let headerSize = 28
    private static let entrySize = 8
    private static let tileSize = 64
    /// Far above any real screen, and low enough that no size computed from it can overflow.
    private static let maxSide = 16384

    public let number: UInt32
    public let captureNanos: UInt64
    public let width, height: Int
    public let format: PixelFormat
    public let isKeyframe: Bool
    public let tiles: [EncodedTile]

    public init(number: UInt32, captureNanos: UInt64, width: Int, height: Int,
                format: PixelFormat, isKeyframe: Bool, tiles: [EncodedTile]) {
        self.number = number
        self.captureNanos = captureNanos
        self.width = width
        self.height = height
        self.format = format
        self.isKeyframe = isKeyframe
        self.tiles = tiles
    }

    /// The size of the payload when every tile is stored raw.
    public static func maxEncodedSize(width: Int, height: Int, format: PixelFormat) -> Int {
        let grid = TileGrid(width: width, height: height, tileSize: tileSize)
        return (0 ..< grid.count).reduce(headerSize + grid.count * entrySize) {
            let rect = grid.rect($1)
            return $0 + format.rawSize(width: rect.width, height: rect.height)
        }
    }

    /// Tiles may be given in any order, because threads finish them in any order.
    public func encoded() -> Data {
        let sorted = tiles.sorted { $0.index < $1.index }
        assert(isValid(sorted), "the other side would refuse this packet")
        let size = sorted.reduce(Self.headerSize + sorted.count * Self.entrySize) { $0 + $1.bytes.count }
        var data = Data(capacity: size)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        put(number)
        put(format.rawValue)
        put(UInt8(isKeyframe ? 1 : 0))
        put(UInt16(Self.tileSize))
        put(UInt32(width))
        put(UInt32(height))
        put(UInt32(sorted.count))
        put(captureNanos)
        for tile in sorted {
            put(tile.index)
            put(UInt32(tile.bytes.count))
        }
        for tile in sorted { data.append(tile.bytes) }
        return data
    }

    /// The rules of `parse`.
    private func isValid(_ sorted: [EncodedTile]) -> Bool {
        guard (1 ... Self.maxSide).contains(width), (1 ... Self.maxSide).contains(height) else { return false }
        let grid = TileGrid(width: width, height: height, tileSize: Self.tileSize)
        return (!isKeyframe || sorted.count == grid.count)
            && zip(sorted, sorted.dropFirst()).allSatisfy { $0.index < $1.index }
            && sorted.allSatisfy {
                guard $0.index < grid.count else { return false }
                let rect = grid.rect(Int($0.index))
                let rawSize = format.rawSize(width: rect.width, height: rect.height)
                return !$0.bytes.isEmpty && $0.bytes.count <= rawSize && $0.isCompressed == ($0.bytes.count < rawSize)
            }
    }

    /// The bytes come from another device, so every size is checked before it is used.
    public init(decoding data: Data) throws {
        self = try data.withUnsafeBytes { try Self.parse($0, of: data) }
    }

    private static func parse(_ bytes: UnsafeRawBufferPointer, of data: Data) throws -> FramePacket {
        func get<T: FixedWidthInteger>(_ offset: Int, as type: T.Type = T.self) -> T {
            T(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: T.self))
        }
        guard bytes.count >= headerSize,
              let format = PixelFormat(rawValue: get(4)),
              get(5, as: UInt8.self) <= 1,
              get(6, as: UInt16.self) == tileSize
        else { throw WireError.malformed }
        let isKeyframe = get(5, as: UInt8.self) == 1
        let width = Int(get(8, as: UInt32.self)), height = Int(get(12, as: UInt32.self))
        guard (1 ... maxSide).contains(width), (1 ... maxSide).contains(height) else { throw WireError.malformed }
        let grid = TileGrid(width: width, height: height, tileSize: tileSize)
        let count = Int(get(16, as: UInt32.self))
        guard count <= grid.count,
              count <= (bytes.count - headerSize) / entrySize,
              !isKeyframe || count == grid.count
        else { throw WireError.malformed }

        var tiles: [EncodedTile] = []
        tiles.reserveCapacity(count)
        var next = headerSize + count * entrySize
        var lowest = 0
        for entry in 0 ..< count {
            let offset = headerSize + entry * entrySize
            let index = Int(get(offset, as: UInt32.self))
            let size = Int(get(offset + 4, as: UInt32.self))
            guard index >= lowest, index < grid.count else { throw WireError.malformed }
            let rect = grid.rect(index)
            let rawSize = format.rawSize(width: rect.width, height: rect.height)
            guard size > 0, size <= rawSize, size <= bytes.count - next else { throw WireError.malformed }
            // Slices of the payload, because copying up to 44 MB would take a good part of a frame's time.
            let start = data.startIndex + next
            tiles.append(EncodedTile(index: UInt32(index), bytes: data[start ..< start + size],
                                     isCompressed: size < rawSize))
            next += size
            lowest = index + 1
        }
        guard next == bytes.count else { throw WireError.malformed }
        return FramePacket(number: get(0), captureNanos: get(20), width: width, height: height,
                           format: format, isKeyframe: isKeyframe, tiles: tiles)
    }
}
