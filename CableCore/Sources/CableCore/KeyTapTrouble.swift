import Foundation

/// Counts how often macOS turns off the watch over the brightness keys. If that goes on, watching them would hold up the
/// keyboard again and again, so it pauses. All times are in seconds, on a clock that never goes back.
public struct KeyTapTrouble: Sendable {
    private static let most = 2
    private static let window: TimeInterval = 10, pause: TimeInterval = 60

    private var times: [TimeInterval] = []
    private var pauseEnd = -TimeInterval.infinity

    public init() {}

    /// macOS turned it off. Returns whether to turn it on again. Otherwise remove it until `mayWatch`.
    public mutating func disabled(at time: TimeInterval) -> Bool {
        times = times.filter { time < $0 + Self.window } + [time]
        guard times.count > Self.most else { return true }
        times = []
        pauseEnd = time + Self.pause
        return false
    }

    public func mayWatch(at time: TimeInterval) -> Bool { time >= pauseEnd }
}
