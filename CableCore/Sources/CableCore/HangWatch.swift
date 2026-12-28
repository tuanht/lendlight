/// Decides when a stopped app has to be ended, because it holds this Mac's pointer and can't give it back any more. It counts
/// quiet looks instead of time, so that a Mac that wakes from sleep isn't taken for an app that hangs.
public struct HangWatch: Sendable {
    /// A look every `step` seconds, and this many quiet ones in a row.
    public static let step = 0.25, patience = 12

    private var isHolding = false
    private var quiet = 0

    public init() {}

    /// A word from the app. `isHolding` while it has the pointer or a tap.
    public mutating func heard(isHolding: Bool) {
        self.isHolding = isHolding
        quiet = 0
    }

    /// Returns whether to end the app now.
    public mutating func heardNothing() -> Bool {
        quiet += 1
        return isHolding && quiet >= Self.patience
    }
}
