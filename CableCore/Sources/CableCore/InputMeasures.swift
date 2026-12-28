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
        /// How far this way and the pointer's were apart at most.
        public let mostApart: Double
        /// How far both went to the right, left, down and up, each on its own.
        public let ways, pointerWays: [Double]
        /// How far the pointer got from its first place at most.
        let reach: Double
        /// At least one in ten readings has a fraction. Whole points would make pointing coarser than on the Mac.
        public var isFine: Bool { readings > 0 && fractions * 10 >= readings }
        /// To 1 point, or 2 percent of a long way, at every moment. A finger that goes to and fro ends near its first place, and
        /// with short turns even a wrong scale stays near, so each direction has to be right to 5 percent too.
        public var addsUp: Bool {
            mostApart <= max(1, 0.02 * reach) && zip(ways, pointerWays).allSatisfy { abs($0 - $1) <= max(1, 0.05 * $1) }
        }
    }

    private struct Sum {
        var fractions = 0, readings = 0
        var total = CGVector.zero, mostApart = 0.0
        var ways = [0.0, 0, 0, 0]

        /// `pointer` is how far the pointer is from its first place.
        mutating func add(_ movement: CGVector, pointer: CGVector) {
            defer { mostApart = max(mostApart, hypot(total.dx - pointer.dx, total.dy - pointer.dy)) }
            guard movement != .zero else { return }
            readings += 1
            // Places have binary fractions of their own, so don't take a rounding error for one.
            if [movement.dx, movement.dy].contains(where: { abs($0 - $0.rounded()) > 0.001 }) { fractions += 1 }
            total.dx += movement.dx
            total.dy += movement.dy
            for (index, way) in [movement.dx, -movement.dx, movement.dy, -movement.dy].enumerated() where way > 0 { ways[index] += way }
        }
    }

    /// Less says nothing: a wrong scale would hide behind the 1 point that is allowed.
    private static let leastReadings = 100, leastPath = 50.0

    private var first: CGPoint?, last: CGPoint?
    private var readings = 0
    private var path = 0.0, reach = 0.0
    private var deltas = Sum(), location = Sum(), unaccelerated = Sum()

    public init() {}

    /// One event. `location` is where the pointer is after it.
    public mutating func add(deltas: CGVector, unaccelerated: CGVector, location: CGPoint) {
        defer { last = location }
        // The way to the first place is unknown.
        guard let first, let last else { return first = location }
        let pointer = CGVector(dx: location.x - first.x, dy: location.y - first.y)
        readings += 1
        path += hypot(location.x - last.x, location.y - last.y)
        reach = max(reach, hypot(pointer.dx, pointer.dy))
        self.deltas.add(deltas, pointer: pointer)
        self.unaccelerated.add(unaccelerated, pointer: pointer)
        self.location.add(CGVector(dx: location.x - last.x, dy: location.y - last.y), pointer: pointer)
    }

    /// In the order in which they are wanted.
    public var findings: [Finding] {
        guard let first, let last else { return [] }
        let travelled = CGVector(dx: last.x - first.x, dy: last.y - first.y)
        return [(MovementSource.deltas, deltas), (.location, location), (.unaccelerated, unaccelerated)].map {
            Finding(source: $0, fractions: $1.fractions, readings: $1.readings, sum: $1.total, travelled: travelled,
                    mostApart: $1.mostApart, ways: $1.ways, pointerWays: location.ways, reach: reach)
        }
    }

    /// Whether the pointer moved enough to tell.
    public var hasEnough: Bool { readings >= Self.leastReadings && path >= Self.leastPath }

    /// Nil when none has fractions and adds up, or without `hasEnough`.
    public var best: MovementSource? { !hasEnough ? nil : findings.first { $0.isFine && $0.addsUp }?.source }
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
    /// Of `count`. The others are scroll steps.
    public private(set) var movements = 0

    public init() {}

    public var count: Int { packets.count }

    public mutating func sent(_ packet: InputPacket, at nanos: UInt64) {
        switch packet.event {
        case .move: movements += 1
        case .scroll: break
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
    /// Of `count`. The others are scroll steps.
    public private(set) var movements = 0
    private var lastMove: Int?
    /// Before the first movement. It counts for that one.
    private var earlyDrift = CGVector.zero

    public init() {}

    public var count: Int { packets.count }

    /// `drift` is how far the pointer had gone without the Mac just before. It counts whatever the packet is, because nothing
    /// tells it again.
    public mutating func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64) {
        drifted(drift)
        switch packet.event {
        case .move(let dx, let dy):
            movements += 1
            lastMove = effects.count
            effects.append(InputPacket(sequence: packet.sequence, nanos: packet.nanos,
                                       event: .move(dx: dx + earlyDrift.dx, dy: dy + earlyDrift.dy)))
            earlyDrift = .zero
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
        guard let index = lastMove, case .move(let dx, let dy) = effects[index].event else {
            earlyDrift.dx += drift.dx
            earlyDrift.dy += drift.dy
            return
        }
        effects[index] = InputPacket(sequence: effects[index].sequence, nanos: effects[index].nanos,
                                     event: .move(dx: dx + drift.dx, dy: dy + drift.dy))
    }

    public var report: FeelReport { FeelReport(sent: packets, played: effects, playedAt: postedAt) }

    /// The one of `report`, or the drift when there was no movement at all.
    public var distanceError: Double { max(report.distanceError, hypot(earlyDrift.dx, earlyDrift.dy)) }
}

extension FeelReport {
    /// What the trackpad has to reach, in points and seconds.
    public static let mostDistance = 1.0, mostUnevenness = 0.002, mostDelay = 0.003, mostDelay99 = 0.008

    public var isComplete: Bool { missing == 0 && outOfOrder == 0 }
}
