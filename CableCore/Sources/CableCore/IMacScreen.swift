import Foundation

/// Lets the iMac's screen follow the Mac's, while the Mac shows its picture here. Otherwise it belongs to the iMac's own user.
/// Use one for all connections, because a Mac could otherwise get around the limits by connecting again.
/// All times are in seconds, on a clock that never goes back.
public struct IMacScreen: Sendable {
    /// Only from the Mac that is approved and connected.
    public enum Event: Equatable, Sendable {
        /// The Mac sends its picture, or the iMac shows its own desktop.
        case display(isOn: Bool)
        case status(ScreenStatus)
        /// The connection ended.
        case ended
        /// Report it about once a second.
        case tick
    }

    public enum Action: Equatable, Sendable { case wake, sleep }

    /// Between two sleeps, and between two wakes without a sleep in between.
    private static let pause: TimeInterval = 10
    /// After that, the iMac's user may already work on the desktop.
    private static let latestSleep: TimeInterval = 2

    private var isOn = false
    private var status: ScreenStatus?
    /// What the Mac wants and didn't get yet.
    private var due: Action?
    private var dueSince: TimeInterval = 0
    /// Sent to sleep and not woken since.
    private var isDark = false
    private var lastSleep = -TimeInterval.infinity, lastWake = -TimeInterval.infinity

    public init() {}

    /// Whether to keep the screen from going to sleep by itself.
    public var staysAwake: Bool { isOn && (status == .active || status == .locked) }

    public mutating func handle(_ event: Event, at time: TimeInterval) -> Action? {
        let wasAwake = staysAwake
        switch event {
        case .display(let isOn): self.isOn = isOn
        case .status(let status): self.status = status
        case .ended: (isOn, status) = (false, nil)
        case .tick: break
        }
        if staysAwake != wasAwake {
            // Only a Mac that goes to sleep takes the screen along, not one that connects asleep.
            due = staysAwake ? .wake : isOn && status == .asleep ? .sleep : nil
            dueSince = time
        } else if !isOn || status == .noPicture || due == .sleep && time - dueSince > Self.latestSleep {
            due = nil
        }
        return takeDue(at: time)
    }

    private mutating func takeDue(at time: TimeInterval) -> Action? {
        switch due {
        case .sleep where time - lastSleep >= Self.pause:
            lastSleep = time
            isDark = true
        case .wake where isDark || time - lastWake >= Self.pause:
            lastWake = time
            isDark = false
        default:
            return nil
        }
        defer { due = nil }
        return due
    }
}
