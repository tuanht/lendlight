import Foundation

/// Keeps the app from fighting macOS or the user without end over a mirrored screen:
/// at most 5 detaches in a row, starting again after 5 seconds without a try.
public struct DetachLimit: Sendable {
    private var inARow = 0
    private var lastTry = -TimeInterval.infinity

    public init() {}

    /// Call it before each detach. `time` is in seconds, on a clock that never goes back.
    public mutating func allowsDetach(at time: TimeInterval) -> Bool {
        if time - lastTry >= 5 { inARow = 0 }
        lastTry = time
        guard inARow < 5 else { return false }
        inARow += 1
        return true
    }
}
