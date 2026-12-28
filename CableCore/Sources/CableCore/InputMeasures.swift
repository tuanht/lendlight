import CoreGraphics
import Foundation

/// Compares the ways to read a slow movement, while the pointer moves freely on the Mac.
public struct FineMovement: Sendable {
    public struct Finding: Equatable, Sendable {
        public let source: MovementSource
        /// How many of the readings had fractions of a point, and how many weren't zero.
        public let fractions, readings: Int
        /// The distance they add up to.
        public let sum: CGVector
        /// How far this way and the pointer's were apart at most.
        public let mostApart: Double
        /// How far both went in all strokes to the right, left, down and up.
        public let ways, pointerWays: [Double]
        /// At least one in ten readings has a fraction. Whole points would make pointing coarser than on the Mac.
        public var isFine: Bool { readings > 0 && fractions * 10 >= readings }
        /// It stays near the pointer at every moment. A finger that goes to and fro comes back, and with short strokes even a
        /// wrong scale stays near, so each direction has to be right too.
        public let addsUp: Bool
    }

    private struct Sum {
        var fractions = 0, readings = 0
        var total = CGVector.zero, mostApart = 0.0

        /// `pointer` is how far the pointer is from its first place.
        mutating func add(_ movement: CGVector, pointer: CGVector) {
            defer { mostApart = max(mostApart, hypot(total.dx - pointer.dx, total.dy - pointer.dy)) }
            guard movement != .zero else { return }
            readings += 1
            // Places have binary fractions of their own, so don't take a rounding error for one.
            if [movement.dx, movement.dy].contains(where: { !FineMovement.isWhole($0) }) { fractions += 1 }
            total.dx += movement.dx
            total.dy += movement.dy
        }
    }

    /// The strokes to and fro along one axis, by the pointer's place. A finger always shakes a little, and what is shorter than
    /// `least` belongs to the stroke around it.
    private struct Strokes {
        /// Longer than the shaking and than what rounding does to a place.
        private static let least = 3.0

        /// How far everything has gone: the place, the delta fields, and the fields 170 and 171.
        typealias Way = SIMD3<Double>

        private var low = Way.zero, high = Way.zero
        /// 1 or -1. Before the first stroke, it is 0.
        private var direction = 0.0
        private var start = Way.zero, farthest = Way.zero
        /// Of the strokes that are over.
        private var upwards = Way.zero, downwards = Way.zero
        private var upCount = 0, downCount = 0

        mutating func add(_ way: Way) {
            if direction == 0 {
                if way.x < low.x { low = way }
                if way.x > high.x { high = way }
                if way.x - low.x >= Self.least { begin(1, from: low, at: way) } else if high.x - way.x >= Self.least {
                    begin(-1, from: high, at: way)
                }
            } else if (way.x - farthest.x) * direction > 0 {
                farthest = way
            } else if (farthest.x - way.x) * direction >= Self.least {
                (upwards, downwards, upCount, downCount) = (up.way, down.way, up.count, down.count)
                begin(-direction, from: farthest, at: way)
            }
        }

        private mutating func begin(_ direction: Double, from start: Way, at way: Way) {
            self.direction = direction
            self.start = start
            farthest = way
        }

        /// Both with the stroke that still runs, as positive distances.
        var up: (way: Way, count: Int) { direction > 0 ? (upwards + (farthest - start), upCount + 1) : (upwards, upCount) }
        var down: (way: Way, count: Int) { direction < 0 ? (downwards + (start - farthest), downCount + 1) : (downwards, downCount) }
    }

    /// Less says nothing: a wrong scale would hide behind the differences that are allowed.
    private static let leastReadings = 100, leastPath = 50.0

    private var first: CGPoint?, last: CGPoint?
    private var readings = 0
    private var reach = 0.0
    /// Whether all places so far had whole points, or whole and half ones.
    private var hasWholePlaces = true, hasHalfPlaces = true
    private var deltas = Sum(), location = Sum(), unaccelerated = Sum()
    private var sideways = Strokes(), upright = Strokes()

    public init() {}

    /// One event. `location` is where the pointer is after it.
    public mutating func add(deltas: CGVector, unaccelerated: CGVector, location: CGPoint) {
        defer { last = location }
        hasWholePlaces = hasWholePlaces && Self.isWhole(location.x) && Self.isWhole(location.y)
        hasHalfPlaces = hasHalfPlaces && Self.isWhole(location.x * 2) && Self.isWhole(location.y * 2)
        // The way to the first place is unknown.
        guard let first, let last else { return first = location }
        let pointer = CGVector(dx: location.x - first.x, dy: location.y - first.y)
        readings += 1
        reach = max(reach, hypot(pointer.dx, pointer.dy))
        self.deltas.add(deltas, pointer: pointer)
        self.unaccelerated.add(unaccelerated, pointer: pointer)
        self.location.add(CGVector(dx: location.x - last.x, dy: location.y - last.y), pointer: pointer)
        sideways.add([pointer.dx, self.deltas.total.dx, self.unaccelerated.total.dx])
        upright.add([pointer.dy, self.deltas.total.dy, self.unaccelerated.total.dy])
    }

    public var findings: [Finding] {
        guard first != nil else { return [] }
        let directions = [sideways.up, sideways.down, upright.up, upright.down], pointerWays = directions.map(\.way.x)
        // How much of the way macOS may keep to itself when it rounds the place.
        let rounding = hasWholePlaces ? 1 : hasHalfPlaces ? 0.5 : 0
        return [(MovementSource.deltas, deltas, 1), (.unaccelerated, unaccelerated, 2), (.location, location, 0)].map { source, sum, index in
            let ways = directions.map(\.way[index])
            // Along both axes at once, two roundings are 1.42 times as long.
            let isNear = sum.mostApart <= max(1, 1.5 * rounding, 0.02 * reach)
            let areRight = directions.allSatisfy { way, count in
                abs(way[index] - way.x) <= max(1, 0.05 * way.x + rounding * Double(count))
            }
            return Finding(source: source, fractions: sum.fractions, readings: sum.readings, sum: sum.total, mostApart: sum.mostApart,
                           ways: ways, pointerWays: pointerWays, addsUp: isNear && areRight)
        }
    }

    /// Whether the pointer moved enough to tell, in strokes.
    public var hasEnough: Bool {
        readings >= Self.leastReadings
            && [sideways.up, sideways.down, upright.up, upright.down].map(\.way.x).reduce(0, +) >= Self.leastPath
    }

    /// The first that has fractions and adds up. Never the place, which stands still while the pointer is frozen. Nil without
    /// any, or without `hasEnough`.
    public var best: MovementSource? { hasEnough ? findings.first { $0.source != .location && $0.isFine && $0.addsUp }?.source : nil }

    /// Only the place has fractions, so the movement is finer than what can be read while the pointer is frozen.
    public var isOnlyPlaceFine: Bool { hasEnough && best == nil && findings.contains { $0.source == .location && $0.isFine } }

    private static func isWhole(_ value: Double) -> Bool { abs(value - value.rounded()) <= 0.001 }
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
