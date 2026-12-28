import Foundation

/// Notices when the other side of a connection is gone without a word. Both sides send a `heartbeat` every second,
/// and anything else they send counts as well.
public struct Silence: Sendable {
    public static let heartbeatInterval: TimeInterval = 1
    public static let patience: TimeInterval = 3

    private var lastHeard: TimeInterval

    /// All times are in seconds, on a clock that never goes back.
    public init(from time: TimeInterval) {
        lastHeard = time
    }

    public mutating func heard(at time: TimeInterval) {
        lastHeard = time
    }

    public func isTooLong(at time: TimeInterval) -> Bool {
        time - lastHeard >= Self.patience
    }
}
