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
    /// A picture that lasted so long after its first frame ends a row of failures. Short, because the user can pick one size
    /// after the other.
    private static let timeToRecover: TimeInterval = 2

    /// macOS reported that the displays sleep.
    public private(set) var isAsleep = false
    private var wokeAt = -TimeInterval.infinity, changedAt = -TimeInterval.infinity
    /// The first failure since the picture last worked.
    private var failingSince: TimeInterval? { didSet { if failingSince == nil { wasSilent = false } } }
    /// One of these failures was a silent capture.
    private var wasSilent = false
    /// The first frame since the last failure.
    private var showedAt: TimeInterval?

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

    /// The picture starts for another reason than a failure, such as a new connection or a click.
    public mutating func started() {
        failingSince = nil
        showedAt = nil
    }

    /// The first frame came. A still screen may bring no other, so call it only once for each start of the capture.
    public mutating func showed(at time: TimeInterval) {
        showedAt = time
    }

    /// `displaySleeps` is what macOS says about the display now, which can come before its report or without one.
    /// `isSilent`: the capture began without an error, and macOS then said nothing about the display.
    public mutating func failed(at time: TimeInterval, displaySleeps: Bool, hasWaited: Bool, isSilent: Bool = false) -> Answer {
        if isAsleep { return .waitForWaking }
        if let showedAt, time - showedAt >= Self.timeToRecover { failingSince = nil }
        showedAt = nil
        let since = failingSince ?? time
        failingSince = since
        let isFirstSilence = isSilent && !wasSilent
        if isSilent { wasSilent = true }
        // Not for ever, because the iMac stays awake meanwhile.
        if time - wokeAt < Self.timeToWake || displaySleeps && time - since < Self.timeToWake { return .tryAgain(after: 1) }
        if time - changedAt < Self.timeToChange, time - since < Self.mostTime { return .tryAgain(after: 1) }
        // It took so long to notice that the last change may be too old by now. Only once, because each try takes as long again.
        if isFirstSilence { return .tryAgain(after: 1) }
        if !displaySleeps, !hasWaited { return .lookAgain(after: 1) }
        failingSince = nil
        return .giveUp
    }
}
