import Foundation

/// Decides on the iMac what its brightness does. The app reports what happens and carries out the commands, in their order.
/// A level is the position of macOS's own brightness slider, from 0 to 1.
public struct BrightnessPolicy: Sendable {
    public enum Event: Equatable, Sendable {
        /// The level that matches the MacBook's screen. `byKey` when a brightness key on the MacBook caused it.
        case source(level: Double, byKey: Bool)
        /// There is no level to follow: following is off, or the MacBook's lid is closed.
        case noSource
        /// The iMac's automatic brightness was switched, by the app or by the user.
        case automatic(isOn: Bool)
        /// `setAutomatic(false)` didn't work.
        case switchFailed
        /// A brightness key for the iMac, whose present level is `current`. While following, it goes to `level` if there is one.
        case step(count: Int, fine: Bool, current: Double, level: Double? = nil)
        /// The user changed the level on the iMac itself.
        case changedOnIMac(level: Double)
        /// The connection is over for good, not only interrupted.
        case disconnected
    }

    public enum Command: Equatable, Sendable {
        /// Note the iMac's present level and automatic setting.
        case save
        case setAutomatic(Bool)
        /// Automatic brightness has to be turned off by hand.
        case askUser
        case ease(to: Double, over: TimeInterval)
        /// Show the indicator with this level.
        case show(Double)
        /// Tell the Mac that the user set this level here, so that its own screen gets it too.
        case tell(Double)
        /// Bring back what `save` noted, and drop it.
        case restore
        /// Drop what `save` noted.
        case forget
    }

    private enum Phase: Sendable {
        case idle
        /// Waits until automatic brightness is off.
        case switching
        case following, failed, paused
    }

    /// Never black.
    private static let range = 1.0 / 16 ... 1
    private static let followingTime: TimeInterval = 1
    private static let keyTime: TimeInterval = 0.1

    private var phase = Phase.idle
    private var automaticIsOn: Bool
    /// The app switched automatic brightness off, or is about to, and has to give it back.
    private var owesAutomatic = false
    /// `save` was given, and neither `restore` nor `forget` since.
    private var hasSaved = false
    /// The newest from the MacBook.
    private var sourceLevel = 0.0
    /// Where the iMac's level is, or goes, while following.
    private var target = 0.0

    /// `automaticIsOn` is false when the setting can't be read, because nothing could be put back.
    public init(automaticIsOn: Bool) {
        self.automaticIsOn = automaticIsOn
    }

    public var following: BrightnessMessage.Following {
        switch phase {
        case .idle, .switching: .none
        case .following: .following
        case .failed: .failed
        case .paused: .paused
        }
    }

    public mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case .source(let level, let byKey):
            return source(level, byKey: byKey)
        case .noSource:
            phase = .idle
            guard owesAutomatic else { return [] }
            returnAutomatic()
            return [.setAutomatic(true)] + forget()
        case .automatic(let isOn):
            automaticIsOn = isOn
            return isOn ? automaticTurnedOn() : automaticTurnedOff()
        case .switchFailed:
            guard phase == .switching else { return [] }
            phase = .failed
            owesAutomatic = false
            return forget() + [.askUser]
        case .step(let count, let isFine, let current, let level):
            return step(by: count, isFine: isFine, from: current, to: level)
        case .changedOnIMac(let level):
            guard phase == .following else { return phase == .idle ? forget() : [] }
            target = level
            return [.tell(level)]
        case .disconnected:
            phase = .idle
            guard hasSaved else { return [] }
            hasSaved = false
            if owesAutomatic { returnAutomatic() }
            return [.restore]
        }
    }

    // MARK: Following

    private mutating func source(_ level: Double, byKey: Bool) -> [Command] {
        sourceLevel = level
        switch phase {
        case .idle:
            guard automaticIsOn else { return save() + [follow()] }
            phase = .switching
            owesAutomatic = true
            return save() + [.setAutomatic(false)]
        case .following:
            // Somebody who presses a key waits for the screen.
            return [follow(over: byKey ? Self.keyTime : Self.followingTime)]
        case .switching, .failed, .paused:
            return []
        }
    }

    private mutating func follow(over time: TimeInterval = followingTime) -> Command {
        phase = .following
        target = Self.inRange(sourceLevel)
        return .ease(to: target, over: time)
    }

    private mutating func step(by count: Int, isFine: Bool, from current: Double, to given: Double?) -> [Command] {
        let isFollowing = phase == .following
        let level = isFollowing ? given.map(Self.inRange) ?? Self.stepped(by: count, isFine: isFine, from: target)
            : Self.stepped(by: count, isFine: isFine, from: current)
        // The Mac moves its own screen too, and its next `source` says so.
        if isFollowing { target = level }
        // After following, a chosen level stays.
        return (phase == .idle ? forget() : []) + [.ease(to: level, over: Self.keyTime), .show(level)]
    }

    /// Where a brightness key moves a screen from `level`. The Mac uses it for its own screen too.
    public static func stepped(by count: Int, isFine: Bool, from level: Double) -> Double {
        inRange(isFine ? level + Double(count) / 64 : fullStep(count, from: level))
    }

    /// Always one of macOS's 16 steps, also from a level in between. One that is almost reached already doesn't count, because
    /// the press would hardly be seen.
    private static func fullStep(_ count: Int, from level: Double) -> Double {
        let position = level * 16, almost = 0.2
        let first = count > 0 ? (position + almost).rounded(.down) : (position - almost).rounded(.up)
        return (first + Double(count)) / 16
    }

    public static func inRange(_ level: Double) -> Double {
        min(max(level, range.lowerBound), range.upperBound)
    }

    // MARK: Automatic brightness

    private mutating func automaticTurnedOn() -> [Command] {
        // Still on, because the switch takes a moment.
        guard phase != .switching else { return [] }
        if phase == .following { phase = .paused }
        owesAutomatic = false
        return forget()
    }

    private mutating func automaticTurnedOff() -> [Command] {
        switch phase {
        case .switching: return [follow()]
        // The user did it, so it stays off afterwards.
        case .failed, .paused: return save() + [follow()]
        case .idle, .following: return []
        }
    }

    private mutating func returnAutomatic() {
        owesAutomatic = false
        automaticIsOn = true
    }

    // MARK: What was before

    private mutating func save() -> [Command] {
        guard !hasSaved else { return [] }
        hasSaved = true
        return [.save]
    }

    private mutating func forget() -> [Command] {
        guard hasSaved else { return [] }
        hasSaved = false
        return [.forget]
    }
}
