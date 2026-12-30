/// Turning off "Open at login" on the iMac, which first needs a new copy of the app. That takes a while, and the user can
/// click again meanwhile. The last click wins.
public struct LoginHandOver: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case startCopy
        /// A new copy is already on its way.
        case wait
        /// Install the update that waits, and turn it off after that.
        case updateFirst
    }

    private var isRunning = false
    private var isWanted = false

    public init() {}

    /// Show the switch as off then, although macOS doesn't know yet.
    public var isTurningOff: Bool { isRunning && isWanted }

    /// `updateWaits` means that Sparkle replaces the app when this copy quits. The new copy would run already then.
    public mutating func turnOff(updateWaits: Bool) -> Step {
        if updateWaits, !isRunning { return .updateFirst }
        defer { isRunning = true }
        isWanted = true
        return isRunning ? .wait : .startCopy
    }

    /// Returns whether to turn it on. Otherwise it was never off.
    public mutating func turnOn() -> Bool {
        isWanted = false
        return !isRunning
    }

    /// The new copy is there, or none came. Returns whether to turn it off now and end this copy. If not, this one stays, and
    /// a new one ends by itself.
    public mutating func finish(hasNewCopy: Bool) -> Bool {
        defer { isRunning = false }
        return hasNewCopy && isWanted
    }
}
