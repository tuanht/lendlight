import Foundation

/// What the Mac tells the iMac about its screen, and how long the lock screen stays visible.
/// All times are in seconds, on a clock that never goes back and goes on while the Mac sleeps.
public struct MacScreen: Sendable {
    public enum Event: Equatable, Sendable {
        /// With `lockedTime`.
        case locked(for: TimeInterval)
        case unlocked
        /// All displays went to sleep, or woke.
        case slept, woke
        /// Another user has this Mac now, by fast user switching, or this one is back.
        case switchedAway, switchedBack
        case power(hasBattery: Bool, isOnCharger: Bool)
        case connection(isOpen: Bool, isPaused: Bool, picture: IMacLink.Picture)
    }

    private static let minutesKey = "lockedDisplayMinutes"

    private var isAsleep = false
    private var isLocked = false
    private var lockedUntil: TimeInterval = 0
    /// False until the first report.
    private var isOnMains = false
    private var isConnected = false, isPaused = false
    private var picture = IMacLink.Picture.on

    public init() {}

    /// 10 minutes, unless the user set `lockedDisplayMinutes`.
    public static func lockedTime(in settings: UserDefaults) -> TimeInterval {
        guard settings.object(forKey: minutesKey) != nil else { return 600 }
        return min(max(settings.double(forKey: minutesKey), 0) * 60, 86_400)
    }

    public mutating func handle(_ event: Event, at time: TimeInterval) {
        switch event {
        case .locked(let length):
            guard !isLocked else { return }
            isLocked = true
            lockedUntil = time + length
        case .unlocked:
            isLocked = false
        case .slept:
            isAsleep = true
        case .woke:
            isAsleep = false
        case .switchedAway, .switchedBack:
            break
        case .power(let hasBattery, let isOnCharger):
            isOnMains = isOnCharger || !hasBattery
        case .connection(let isOpen, let isPaused, let picture):
            isConnected = isOpen
            self.isPaused = isPaused
            self.picture = picture
        }
    }

    /// While the user has disconnected the display, the iMac belongs to its own user, so it hears only whether this screen sleeps.
    public var status: ScreenStatus {
        if isPaused { return isAsleep ? .asleep : .active }
        if picture != .on { return .noPicture }
        if isAsleep { return .asleep }
        return isLocked ? .locked : .active
    }

    /// How long the display still has to be kept from going to sleep, or nil when it may sleep as macOS wants.
    public func timeToStayAwake(at time: TimeInterval) -> TimeInterval? {
        guard isConnected, isOnMains, status == .locked, time < lockedUntil else { return nil }
        return lockedUntil - time
    }
}
