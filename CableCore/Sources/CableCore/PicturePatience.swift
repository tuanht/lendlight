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

    /// How long macOS may need until all displays are back, and how long to try when only a report is missing.
    private static let timeToWake: TimeInterval = 10
    /// The same after a change of the displays. A new try can change them again, so there is also an end to all tries together.
    private static let timeToChange: TimeInterval = 10, mostTime: TimeInterval = 30
    /// Creating a display can take a while, so the next try can fail that much later.
    private static let mostBetweenTries: TimeInterval = 20

    /// macOS reported that the displays sleep.
    public private(set) var isAsleep = false
    private var wokeAt = -TimeInterval.infinity, changedAt = -TimeInterval.infinity
    private var failingSince: TimeInterval?, lastFailure = -TimeInterval.infinity

    public init() {}

    public mutating func slept() {
        isAsleep = true
        failingSince = nil
    }

    public mutating func woke(at time: TimeInterval) {
        isAsleep = false
        wokeAt = time
        failingSince = nil
    }

    /// The virtual display is new or has another size, or another screen came, went or changed its mirroring.
    public mutating func displayChanged(at time: TimeInterval) {
        changedAt = time
    }

    /// `displaySleeps` is what macOS says about the display now, which can come before its report or without one.
    public mutating func failed(at time: TimeInterval, displaySleeps: Bool, hasWaited: Bool) -> Answer {
        if isAsleep { return .waitForWaking }
        let since = time - lastFailure < Self.mostBetweenTries ? failingSince ?? time : time
        failingSince = since
        lastFailure = time
        // Not for ever, because the iMac stays awake meanwhile.
        if time - wokeAt < Self.timeToWake || displaySleeps && time - since < Self.timeToWake { return .tryAgain(after: 1) }
        if time - changedAt < Self.timeToChange, time - since < Self.mostTime { return .tryAgain(after: 1) }
        if !displaySleeps, !hasWaited { return .lookAgain(after: 1) }
        failingSince = nil
        return .giveUp
    }
}
