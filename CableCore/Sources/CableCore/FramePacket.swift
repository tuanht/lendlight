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

/// The payload of one `frame` message: a frame, or a part of one. `FrameOrder` checks how they fit together.
public struct FramePacket: Sendable {
    private static let headerSize = 28
    private static let entrySize = 8
    private static let tileSize = 64
    private static let keyframeFlag: UInt8 = 1, continuesFlag: UInt8 = 2
    /// Far above any real screen, and low enough that no size computed from it can overflow.
    private static let maxSide = 16384

    public let number: UInt32
    public let captureNanos: UInt64
    public let width, height: Int
    public let format: PixelFormat
    /// The frame holds every tile.
    public let isKeyframe: Bool
    /// More tiles of the same frame follow in the next packet.
    public let continues: Bool
    public let tiles: [EncodedTile]

    public init(number: UInt32, captureNanos: UInt64, width: Int, height: Int,
                format: PixelFormat, isKeyframe: Bool, continues: Bool = false, tiles: [EncodedTile]) {
        self.number = number
        self.captureNanos = captureNanos
        self.width = width
        self.height = height
        self.format = format
        self.isKeyframe = isKeyframe
        self.continues = continues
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
        return Self.write(number: number, captureNanos: captureNanos, width: width, height: height, format: format,
                          isKeyframe: isKeyframe, continues: continues, tiles: sorted.map { ($0.index, $0.bytes.count) }) { i, place in
            sorted[i].bytes.withUnsafeBytes { place.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
    }

    /// The same as `encoded` for a packet with these tiles of `pixels`, all stored raw. It writes
    /// each tile straight to its place, which saves a copy of the whole picture.
    public static func encodedRaw(number: UInt32, captureNanos: UInt64, grid: TileGrid, isKeyframe: Bool, continues: Bool,
                                  pixels: PicturePixels, tiles: IndexSet) -> Data {
        assert(grid.tileSize == tileSize)
        let format = pixels.format, indexes = Array(tiles)
        let sizes = indexes.map {
            let rect = grid.rect($0)
            return (UInt32($0), format.rawSize(width: rect.width, height: rect.height))
        }
        return write(number: number, captureNanos: captureNanos, width: grid.width, height: grid.height, format: format,
                     isKeyframe: isKeyframe, continues: continues, tiles: sizes) { i, place in
            pixels.writeRaw(grid.rect(indexes[i]), to: place)
        }
    }

    /// Lays out the packet, and lets `body` write the bytes of each tile on several threads.
    private static func write(number: UInt32, captureNanos: UInt64, width: Int, height: Int, format: PixelFormat,
                              isKeyframe: Bool, continues: Bool, tiles: [(index: UInt32, size: Int)],
                              _ body: @Sendable (Int, UnsafeMutableRawPointer) -> Void) -> Data {
        var head = Data(capacity: headerSize + tiles.count * entrySize)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { head.append(contentsOf: $0) }
        }
        put(number)
        put(format.rawValue)
        put((isKeyframe ? keyframeFlag : 0) | (continues ? continuesFlag : 0))
        put(UInt16(tileSize))
        put(UInt32(width))
        put(UInt32(height))
        put(UInt32(tiles.count))
        put(captureNanos)
        for tile in tiles {
            put(tile.index)
            put(UInt32(tile.size))
        }
        var starts: [Int] = [], end = head.count
        starts.reserveCapacity(tiles.count)
        for tile in tiles {
            starts.append(end)
            end += tile.size
        }
        // Not `Data(count:)`, which would first fill up to 44 MB with zeros in one thread.
        guard let bytes = malloc(end) else { fatalError("no memory for a frame") }
        head.withUnsafeBytes { bytes.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let places = starts
        nonisolated(unsafe) let start = bytes
        forEachInParallel(tiles.count, atATime: 80) { body($0, start + places[$0]) }
        return Data(bytesNoCopy: bytes, count: end, deallocator: .free)
    }

    /// The rules of `parse`.
    private func isValid(_ sorted: [EncodedTile]) -> Bool {
        guard (1 ... Self.maxSide).contains(width), (1 ... Self.maxSide).contains(height) else { return false }
        let grid = TileGrid(width: width, height: height, tileSize: Self.tileSize)
        return zip(sorted, sorted.dropFirst()).allSatisfy { $0.index < $1.index }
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
              get(6, as: UInt16.self) == tileSize
        else { throw WireError.malformed }
        let flags = get(5, as: UInt8.self)
        guard flags & ~(keyframeFlag | continuesFlag) == 0 else { throw WireError.malformed }
        let width = Int(get(8, as: UInt32.self)), height = Int(get(12, as: UInt32.self))
        guard (1 ... maxSide).contains(width), (1 ... maxSide).contains(height) else { throw WireError.malformed }
        let grid = TileGrid(width: width, height: height, tileSize: tileSize)
        let count = Int(get(16, as: UInt32.self))
        guard count <= grid.count,
              count <= (bytes.count - headerSize) / entrySize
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
                           format: format, isKeyframe: flags & keyframeFlag != 0, continues: flags & continuesFlag != 0,
                           tiles: tiles)
    }
}
