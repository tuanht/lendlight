/// What the main window says under "Follow the MacBook's brightness".
public enum FollowSituation: Equatable, Sendable {
    case off, following
    /// This Mac has no screen of its own, or macOS doesn't tell its brightness.
    case noScreen, unavailable
    /// The connected iMac has an app that knows nothing of brightness.
    case outdated
    /// Following goes on, but the iMac could adapt its brightness by itself at the same time.
    case unreadable
    case lidClosed
    /// The iMac's automatic brightness couldn't be turned off.
    case failed
    /// The user turned the iMac's automatic brightness on.
    case paused
    /// Switched off, after the user had turned the iMac's automatic brightness off by hand.
    case mayTurnOnAgain

    /// `automatic` and `following` are the iMac's last `state`. Without one, `automatic` is nil.
    public init(isOn: Bool, hasScreen: Bool, isAvailable: Bool, isOutdated: Bool, isLidClosed: Bool,
                automatic: BrightnessMessage.Automatic?, following: BrightnessMessage.Following, mayTurnOnAgain: Bool) {
        if !hasScreen {
            self = .noScreen
        } else if !isAvailable {
            self = .unavailable
        } else if isOutdated {
            self = .outdated
        } else if !isOn {
            self = mayTurnOnAgain ? .mayTurnOnAgain : .off
        } else if isLidClosed {
            self = .lidClosed
        } else {
            switch following {
            case .failed: self = .failed
            case .paused: self = .paused
            case .none, .following: self = automatic == .unknown ? .unreadable : .following
            }
        }
    }

    public var line: String? {
        switch self {
        case .off, .following: nil
        case .noScreen: "This Mac has no built-in screen to follow."
        case .unavailable: "Not available on this version of macOS."
        case .outdated: "Update Lendlight Display on the iMac to use this."
        case .unreadable: "Lendlight can't check the iMac's automatic brightness. Make sure it's off there."
        case .lidClosed: "Continues when the lid is open."
        case .failed: "Turn off automatic brightness on the iMac first."
        case .paused: "Paused, because the iMac's automatic brightness was turned on."
        case .mayTurnOnAgain: "You can turn the iMac's automatic brightness on again."
        }
    }

    public var button: String? {
        switch self {
        case .unreadable, .failed: "Show How…"
        case .paused: "Follow Again"
        default: nil
        }
    }

    /// Whether the switch can be used.
    public var isEnabled: Bool { ![.noScreen, .unavailable, .outdated].contains(self) }

    /// The iMac doesn't follow until the user does something.
    public var isProblem: Bool { self == .failed || self == .paused }
}
