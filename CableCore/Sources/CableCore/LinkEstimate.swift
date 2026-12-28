import Foundation

/// Estimates what the link carries, to tell whether motion would fit in full color.
///
/// It measures while frames are held back, up to a switch to reduced color. That is short, and a Mac that
/// is held up for a moment looks just like a very slow link. So one switch lowers the estimate by half at
/// most. On a slow link, full color soon fails again, and the next switch halves it further. A stall is
/// over by then, so without another switch for a while, the next one starts from the beginning.
///
/// Each tile counts with its full size, also when it was sent compressed.
public struct LinkEstimate: Sendable {
    /// What a tile takes in full color at most.
    private static let tileBytes = 12_288
    /// The 10 Gbit/s of the slowest Thunderbolt network.
    private static let start = 1.25e9
    /// Longer than full color takes to fail on a link that is only just too slow.
    private static let memory: TimeInterval = 3
    /// Motion that needs more than this share would be held back again and again.
    private static let usableShare = 0.8

    public private(set) var bytesPerSecond = start
    private var held: (since: TimeInterval, confirmedTiles: Int)?
    private var lastSwitch: TimeInterval?

    public init() {}

    /// A frame had to wait for a confirmation.
    public mutating func frameHeld(at time: TimeInterval) {
        held = held ?? (time, 0)
    }

    /// A frame did not have to wait.
    public mutating func framePassed() {
        held = nil
    }

    public mutating func confirmed(tiles: Int) {
        held?.confirmedTiles += tiles
    }

    /// Call it when held-back frames caused a switch to reduced color.
    public mutating func switchedToReduced(at time: TimeInterval) {
        let isRepeated = lastSwitch.map { time - $0 < Self.memory } ?? false
        let least = (isRepeated ? bytesPerSecond : Self.start) / 2
        lastSwitch = time
        guard let held, time > held.since else { return bytesPerSecond = least }
        bytesPerSecond = max(Double(held.confirmedTiles * Self.tileBytes) / (time - held.since), least)
    }

    /// Whether 60 frames a second that each change so many tiles would fit.
    public func fitsFullColor(tiles: Int) -> Bool {
        Double(tiles * Self.tileBytes * 60) <= Self.usableShare * bytesPerSecond
    }
}
