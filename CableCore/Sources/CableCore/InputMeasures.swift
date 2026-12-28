import CoreGraphics
import Foundation

/// Compares three ways to read a slow movement, while the pointer moves freely on the Mac.
public struct FineMovement: Sendable {
    public struct Finding: Equatable, Sendable {
        public let source: MovementSource
        /// How many of the readings had fractions of a point, and how many weren't zero.
        public let fractions, readings: Int
        /// The distance they add up to, against the one between the first and the last place of the pointer.
        public let sum, travelled: CGVector
        /// At least one in ten readings has a fraction. Whole points would make pointing coarser than on the Mac.
        public var isFine: Bool { readings > 0 && fractions * 10 >= readings }
        /// To 1 point, or 2 percent of a long way.
        public var addsUp: Bool {
            hypot(sum.dx - travelled.dx, sum.dy - travelled.dy) <= max(1, 0.02 * hypot(travelled.dx, travelled.dy))
        }
    }

    private struct Sum {
        var fractions = 0, readings = 0
        var total = CGVector.zero

        mutating func add(_ movement: CGVector) {
            guard movement != .zero else { return }
            readings += 1
            // Places have binary fractions of their own, so don't take a rounding error for one.
            if [movement.dx, movement.dy].contains(where: { abs($0 - $0.rounded()) > 0.001 }) { fractions += 1 }
            total.dx += movement.dx
            total.dy += movement.dy
        }
    }

    private var first: CGPoint?, last: CGPoint?
    private var deltas = Sum(), location = Sum(), unaccelerated = Sum()

    public init() {}

    /// One event. `location` is where the pointer is after it.
    public mutating func add(deltas: CGVector, unaccelerated: CGVector, location: CGPoint) {
        defer { last = location }
        // The way to the first place is unknown.
        guard let last else { return first = location }
        self.deltas.add(deltas)
        self.unaccelerated.add(unaccelerated)
        self.location.add(CGVector(dx: location.x - last.x, dy: location.y - last.y))
    }

    /// In the order in which they are wanted.
    public var findings: [Finding] {
        guard let first, let last else { return [] }
        let travelled = CGVector(dx: last.x - first.x, dy: last.y - first.y)
        return [(MovementSource.deltas, deltas), (.location, location), (.unaccelerated, unaccelerated)].map {
            Finding(source: $0, fractions: $1.fractions, readings: $1.readings, sum: $1.total, travelled: travelled)
        }
    }

    /// Nil when none has fractions and adds up.
    public var best: MovementSource? { findings.first { $0.isFine && $0.addsUp }?.source }
}

/// How often events come during a movement.
public struct EventRate: Sendable {
    /// A longer one is a pause between two movements.
    private static let longestGap: UInt64 = 100_000_000

    private var last: UInt64?
    private var gaps = Durations()

    public init() {}

    public mutating func add(at nanos: UInt64) {
        if let last, nanos > last, nanos - last < Self.longestGap { gaps.add(from: last, to: nanos) }
        last = nanos
    }

    /// From the usual time between two events. Nil without any.
    public var perSecond: Double? { gaps.seconds(share: 0.5).map { 1 / $0 } }
}

/// What the Mac sent, and when the iMac answered. It keeps movements and scroll steps, and nothing else.
public struct SentTally: Sendable {
    private var packets: [InputPacket] = []
    private var played: [InputPacket] = []
    private var playedAt: [UInt64] = []
    private var bySequence: [UInt32: Int] = [:]
    /// From the event to the network, and to the iMac's answer.
    public private(set) var sending = Durations(), answers = Durations()

    public init() {}

    public var count: Int { packets.count }
    public var movements: Int { packets.filter { if case .move = $0.event { true } else { false } }.count }

    public mutating func sent(_ packet: InputPacket, at nanos: UInt64) {
        switch packet.event {
        case .move, .scroll: break
        default: return
        }
        bySequence[packet.sequence] = packets.count
        packets.append(packet)
        sending.add(from: packet.nanos, to: nanos)
    }

    public mutating func played(_ sequence: UInt32, at nanos: UInt64) {
        guard let index = bySequence[sequence] else { return }
        played.append(packets[index])
        playedAt.append(nanos)
        answers.add(from: packets[index].nanos, to: nanos)
    }

    /// `unevenness99` includes the way back of the answers.
    public var report: FeelReport { FeelReport(sent: packets, played: played, playedAt: playedAt) }
}

/// What the iMac played, and what became of it. It keeps movements and scroll steps, and nothing else.
public struct PlayedTally: Sendable {
    private var packets: [InputPacket] = []
    private var effects: [InputPacket] = []
    private var postedAt: [UInt64] = []
    /// From the arrival of a packet until it was played.
    public private(set) var playing = Durations()
    public private(set) var movementRate = EventRate(), scrollRate = EventRate()

    public init() {}

    public var count: Int { packets.count }
    public var movements: Int { packets.filter { if case .move = $0.event { true } else { false } }.count }

    /// `drift` is how far the pointer had gone without the Mac just before.
    public mutating func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64) {
        switch packet.event {
        case .move(let dx, let dy):
            effects.append(InputPacket(sequence: packet.sequence, nanos: packet.nanos,
                                       event: .move(dx: dx + drift.dx, dy: dy + drift.dy)))
            movementRate.add(at: packet.nanos)
        case .scroll:
            effects.append(packet)
            scrollRate.add(at: packet.nanos)
        default:
            return
        }
        packets.append(packet)
        postedAt.append(posted)
        playing.add(from: arrived, to: posted)
    }

    /// The pointer went on by itself after the last packet.
    public mutating func drifted(_ drift: CGVector) {
        guard let index = effects.lastIndex(where: { if case .move = $0.event { true } else { false } }),
              case .move(let dx, let dy) = effects[index].event else { return }
        effects[index] = InputPacket(sequence: effects[index].sequence, nanos: effects[index].nanos,
                                     event: .move(dx: dx + drift.dx, dy: dy + drift.dy))
    }

    public var report: FeelReport { FeelReport(sent: packets, played: effects, playedAt: postedAt) }
}

extension FeelReport {
    /// What the trackpad has to reach, in points and seconds.
    public static let mostDistance = 1.0, mostUnevenness = 0.002, mostDelay = 0.003, mostDelay99 = 0.008

    public var isComplete: Bool { missing == 0 && outOfOrder == 0 }
}
