import Foundation

/// Compares what one Mac sent with what the other played, to judge whether the trackpad feels the same.
public struct FeelReport: Equatable, Sendable {
    /// How many packets were never played.
    public private(set) var missing: Int
    /// How many were played after a later one, or twice.
    public private(set) var outOfOrder: Int
    /// How far apart the two pointers were at most, in points, or the two scrolled pages if that is more. So whole points
    /// that catch up with the fractions don't add up, but a second acceleration does, also on a way there and back.
    public private(set) var distanceError: Double
    /// In 99 of 100 cases, the time between two played packets differs from the sender's by no more than this.
    public private(set) var unevenness99: TimeInterval

    /// Only movements and scroll steps, in the order they were sent and played. `playedAt` has the times for `played` in
    /// nanoseconds, on any clock.
    public init(sent: [InputPacket], played: [InputPacket], playedAt: [UInt64]) {
        let bySequence = Dictionary(grouping: played, by: \.sequence)
        missing = sent.filter { bySequence[$0.sequence] == nil }.count

        var latest: UInt32?
        outOfOrder = 0
        for packet in played {
            if let latest, packet.sequence <= latest { outOfOrder += 1 }
            latest = max(latest ?? 0, packet.sequence)
        }

        var pointer = CGVector.zero, page = CGVector.zero
        distanceError = 0
        for packet in sent {
            Self.add(packet, times: 1, to: &pointer, &page)
            for copy in bySequence[packet.sequence] ?? [] { Self.add(copy, times: -1, to: &pointer, &page) }
            distanceError = max(distanceError, hypot(pointer.dx, pointer.dy), hypot(page.dx, page.dy))
        }

        let gaps = zip(zip(played, played.dropFirst()), zip(playedAt, playedAt.dropFirst())).map { packets, times in
            abs(Self.seconds(from: times.0, to: times.1) - Self.seconds(from: packets.0.nanos, to: packets.1.nanos))
        }.sorted()
        unevenness99 = gaps.isEmpty ? 0 : gaps[(gaps.count * 99 + 99) / 100 - 1]
    }

    private static func add(_ packet: InputPacket, times factor: Double, to pointer: inout CGVector, _ page: inout CGVector) {
        switch packet.event {
        case .move(let dx, let dy):
            pointer.dx += factor * dx
            pointer.dy += factor * dy
        case .scroll(let step):
            page.dx += factor * step.pointX
            page.dy += factor * step.pointY
        default:
            break
        }
    }

    /// Negative when `end` comes first.
    private static func seconds(from start: UInt64, to end: UInt64) -> TimeInterval {
        Double(Int64(bitPattern: end &- start)) / 1e9
    }
}
