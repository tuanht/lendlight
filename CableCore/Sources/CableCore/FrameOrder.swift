/// Checks that the packets of one connection fit together. A frame is one packet, or several parts
/// with the same number, of which all but the last say that it continues.
public struct FrameOrder: Sendable {
    private struct Unfinished {
        let first: FramePacket
        var tiles = 0
        var lowestNext: UInt32 = 0
    }

    private var lastNumber: UInt32 = 0
    private var unfinished: Unfinished?

    public init() {}

    /// Whether the last packet was the end of its frame. Only then may the picture change.
    public var isComplete: Bool { unfinished == nil }

    public mutating func accept(_ packet: FramePacket) throws {
        var frame = unfinished ?? Unfinished(first: FramePacket(
            number: packet.number, captureNanos: packet.captureNanos, width: packet.width, height: packet.height,
            format: packet.format, isKeyframe: packet.isKeyframe, tiles: []))
        let first = frame.first
        guard packet.number > lastNumber, lastNumber > 0 || packet.isKeyframe,
              packet.number == first.number, packet.captureNanos == first.captureNanos,
              packet.width == first.width, packet.height == first.height,
              packet.format == first.format, packet.isKeyframe == first.isKeyframe,
              !packet.continues || !packet.tiles.isEmpty
        else { throw WireError.malformed }
        if let lowest = packet.tiles.first?.index, let highest = packet.tiles.last?.index {
            guard lowest >= frame.lowestNext else { throw WireError.malformed }
            frame.lowestNext = highest + 1
            frame.tiles += packet.tiles.count
        }
        if packet.continues {
            unfinished = frame
            return
        }
        guard !packet.isKeyframe || frame.tiles == TileGrid(width: packet.width, height: packet.height).count else {
            throw WireError.malformed
        }
        unfinished = nil
        lastNumber = packet.number
    }
}
