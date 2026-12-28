import Foundation

/// Decides when to look at the virtual display's size, and what counts as a disturbance for `DisplaySizePolicy`.
/// All times are in seconds, on a clock that never goes back.
public struct DisplaySizeWatch: Sendable {
    /// What macOS says about the displays at one moment.
    public struct Look: Equatable, Sendable {
        /// Nil while the virtual display has none.
        public let size: ShownSize?
        /// Every display, with the one that it mirrors or 0.
        public let screens: [UInt32: UInt32]

        public init(size: ShownSize?, screens: [UInt32: UInt32]) {
            self.size = size
            self.screens = screens
        }
    }

    /// macOS reports each display on its own, and its change of all of them is done only after the last report.
    private static let pause: TimeInterval = 0.1
    /// After that, the report of the end is missing.
    private static let patience: TimeInterval = 3
    private static let interval: TimeInterval = 1

    private var policy: DisplaySizePolicy
    private var screens: [UInt32: UInt32]?
    private var isDisturbed = true
    private var isAsleep = false
    private var changingSince: TimeInterval?
    private var due: TimeInterval?
    private var lastLook: TimeInterval
    /// Nil after the first look that is not within the 5 seconds any more.
    private var settlesAt: TimeInterval?
    /// The last disturbance.
    public private(set) var disturbedAt: TimeInterval?
    private var captured: ShownSize?
    /// The display showed another size since `captured`, or slept.
    private var isCaptureOld = false

    /// For a display that was just created.
    public init(saved: DisplaySize?, offered: [DisplaySize], at time: TimeInterval) {
        policy = DisplaySizePolicy(saved: saved, offered: offered)
        lastLook = time
        due = time + Self.pause
    }

    /// When to call `looked` next. It changes with every call. Nil while nothing is due.
    public var nextLook: TimeInterval? {
        guard !isAsleep else { return nil }
        if let changingSince { return changingSince + Self.patience }
        return [due, settlesAt.map { min(lastLook + Self.interval, $0) }].compactMap { $0 }.min()
    }

    /// macOS begins to change a display, or is done with it.
    public mutating func reconfigured(isBeginning: Bool, at time: TimeInterval) {
        changingSince = isBeginning ? time : nil
        due = time + Self.pause
    }

    /// The displays went to sleep. What macOS does to them until `woke` is nobody's pick.
    public mutating func slept() {
        isAsleep = true
        isCaptureOld = true
    }

    public mutating func woke(at time: TimeInterval) {
        isAsleep = false
        isDisturbed = true
        due = time + Self.pause
    }

    /// `capture` can also come for the size captured last, and then the capture has to begin anew.
    public mutating func looked(_ look: Look, at time: TimeInterval) -> [DisplaySizePolicy.Command] {
        guard !isAsleep else { return [] }
        lastLook = time
        changingSince = nil
        due = nil
        if let settlesAt, time >= settlesAt { self.settlesAt = nil }
        if isDisturbed || look.screens != screens {
            isDisturbed = false
            screens = look.screens
            settlesAt = time + DisplaySizePolicy.settlingTime
            disturbedAt = time
            _ = policy.handle(.disturbed, at: time)
        }
        guard let size = look.size else { return [] }
        if size != captured { isCaptureOld = true }
        var commands = policy.handle(.shows(size), at: time)
        if commands.isEmpty, isCaptureOld, size == captured { commands = [.capture(size)] }
        if commands.contains(.capture(size)) {
            captured = size
            isCaptureOld = false
        }
        return commands
    }
}
