/// Checks that the packets of one connection fit together. A frame is one packet, or several parts
/// with the same number, of which all but the last say that it continues. Only a keyframe may have another size than the
/// frame before.
public struct FrameOrder: Sendable {
    private struct Unfinished {
        let first: FramePacket
        var tiles = 0
        var lowestNext: UInt32 = 0
    }

    private let panel: PixelSize
    private var lastNumber: UInt32 = 0
    private var size: PixelSize?
    private var unfinished: Unfinished?

    /// Nothing larger than `panel` is accepted.
    public init(panel: PixelSize) {
        self.panel = panel
    }

    /// Whether the last packet was the end of its frame. Only then may the picture change.
    public var isComplete: Bool { unfinished == nil }

    public mutating func accept(_ packet: FramePacket) throws {
        var frame = unfinished ?? Unfinished(first: FramePacket(
            number: packet.number, captureNanos: packet.captureNanos, width: packet.width, height: packet.height,
            format: packet.format, isKeyframe: packet.isKeyframe, tiles: []))
        let first = frame.first, packetSize = PixelSize(width: packet.width, height: packet.height)
        guard packet.number > lastNumber, packet.isKeyframe || packetSize == size,
              packet.width <= panel.width, packet.height <= panel.height,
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
        size = packetSize
    }
}
