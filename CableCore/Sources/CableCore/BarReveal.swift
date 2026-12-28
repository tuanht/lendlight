import Foundation

/// Decides when the iMac's own mouse was really moved, and not only bumped, so that the bar over the picture shows.
public struct BarReveal {
    private static let distance = 20.0
    private static let period: TimeInterval = 0.5

    private var recent: [(time: TimeInterval, distance: Double)] = []

    public init() {}

    /// `distance` is in points. The times are in seconds, on a clock that never goes back.
    public mutating func moved(by distance: Double, at time: TimeInterval) -> Bool {
        recent.removeAll { time - $0.time > Self.period }
        recent.append((time, distance))
        return recent.reduce(0) { $0 + $1.distance } > Self.distance
    }
}
