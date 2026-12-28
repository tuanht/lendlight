import Foundation

/// Decides what it means when macOS ends the capture or creates no virtual display. While the Mac's display sleeps, both are
/// normal. All times are in seconds, on a clock that never goes back.
public struct PicturePatience: Sendable {
    public enum Answer: Equatable, Sendable {
        case waitForWaking
        /// Start the picture again after this time.
        case tryAgain(after: TimeInterval)
        /// Ask once more after this time, with `hasWaited`.
        case lookAgain(after: TimeInterval)
        case giveUp
    }

    /// How long macOS may need until all displays are back.
    private static let timeToWake: TimeInterval = 10

    /// macOS reported that the displays sleep.
    public private(set) var isAsleep = false
    private var wokeAt = -TimeInterval.infinity

    public init() {}

    public mutating func slept() {
        isAsleep = true
    }

    public mutating func woke(at time: TimeInterval) {
        isAsleep = false
        wokeAt = time
    }

    /// `displaySleeps` is what macOS says about the display now, which can come before its report or without one.
    public func failed(at time: TimeInterval, displaySleeps: Bool, hasWaited: Bool) -> Answer {
        if isAsleep { return .waitForWaking }
        if displaySleeps || time - wokeAt < Self.timeToWake { return .tryAgain(after: 1) }
        return hasWaited ? .giveUp : .lookAgain(after: 1)
    }
}
