/// Tells which levels are news, when messages of macOS and a regular check both find them.
public struct LevelChanges: Sendable {
    /// Less than this is only rounding, and nobody sees it.
    private static let least = 0.001

    private var known: Double?

    public init(level: Double?) {
        known = level
    }

    public mutating func isNew(_ level: Double) -> Bool {
        if let known, abs(level - known) < Self.least { return false }
        known = level
        return true
    }
}
