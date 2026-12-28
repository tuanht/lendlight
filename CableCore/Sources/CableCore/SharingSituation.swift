/// What the main window says under "Share keyboard and trackpad".
public enum SharingSituation: Equatable, Sendable {
    case off, needsAccessibility
    /// Also while no iMac is connected.
    case displayOn
    /// Control can begin. The pointer goes over at this edge.
    case ready(ScreenEdge)
    /// The same, but macOS refused the shortcut, because another app has it, for example.
    case readyByEdge(ScreenEdge)
    /// macOS refused to let this app watch the pointer. The menu always works.
    case readyByShortcut, readyByMenu
    /// The iMac is ready, but this Mac isn't.
    case failed
    /// The iMac asks its user.
    case asking
    /// The iMac's user doesn't allow it, or not any more.
    case refused
    case noPermissionOnIMac
    /// The connected iMac has an app that takes no input.
    case outdated

    /// Whether control can begin on this Mac's side.
    public enum Start: Sendable {
        /// Until this Mac is prepared, just after the iMac's answer.
        case unknown
        case possible, failed
    }

    /// `answer` is the iMac's last one, while the connection is for input. `hasEdge` and `hasShortcut` are false when macOS
    /// refused to watch the pointer or the keys.
    public init(isOn: Bool, isAllowed: Bool, isOutdated: Bool, answer: InputReadiness?, start: Start, edge: ScreenEdge,
                hasEdge: Bool, hasShortcut: Bool) {
        if !isOn {
            self = .off
        } else if !isAllowed {
            self = .needsAccessibility
        } else if isOutdated {
            self = .outdated
        } else {
            switch answer {
            case .ready:
                switch start {
                case .unknown: self = .displayOn
                case .possible:
                    if hasEdge {
                        self = hasShortcut ? .ready(edge) : .readyByEdge(edge)
                    } else {
                        self = hasShortcut ? .readyByShortcut : .readyByMenu
                    }
                case .failed: self = .failed
                }
            case .asking: self = .asking
            case .refused, .stopped: self = .refused
            case .noPermission: self = .noPermissionOnIMac
            case nil: self = .displayOn
            }
        }
    }

    public var line: String? {
        switch self {
        case .off: nil
        case .needsAccessibility: "Needs Accessibility, below."
        case .displayOn: "Works while the display is disconnected."
        case .ready(let edge): "Push the pointer through the \(Self.name(edge)) edge, or press Control-Option-Command-K."
        case .readyByEdge(let edge): "Push the pointer through the \(Self.name(edge)) edge."
        case .readyByShortcut: "Press Control-Option-Command-K, or choose Control iMac in the menu."
        case .readyByMenu: "Choose Control iMac in the menu."
        case .failed: "Sharing couldn't start. Turn it off and on again."
        case .asking: "Click Allow on the iMac."
        case .refused: "Turned off on the iMac. Turn it on there in Lendlight Display."
        case .noPermissionOnIMac: "On the iMac, allow Lendlight Display under Accessibility."
        case .outdated: "Update Lendlight Display on the iMac to use this."
        }
    }

    /// The menu names the missing permissions too.
    public var isProblem: Bool { [.needsAccessibility, .noPermissionOnIMac, .failed].contains(self) }

    public var isReady: Bool {
        switch self {
        case .ready, .readyByEdge, .readyByShortcut, .readyByMenu: true
        default: false
        }
    }

    private static func name(_ edge: ScreenEdge) -> String {
        switch edge {
        case .left: "left"
        case .right: "right"
        case .top: "top"
        case .bottom: "bottom"
        }
    }
}

/// What the small panel on the Mac says while it controls the iMac.
public struct ControlPanelText: Equatable, Sendable {
    public static let typingBlocked = "A password field on this Mac is holding the keyboard. "
        + "The trackpad works, but typing doesn't reach the iMac."

    public let title, shortcut: String

    /// `name` as the iMac sent it. `connectsDisplay` is for a Mac with no other screen.
    public init(name: String, connectsDisplay: Bool) {
        title = "Controlling \(PeerName.shown(name))"
        shortcut = connectsDisplay ? "Control-Option-Command-K connects the display again." : "Control-Option-Command-K brings you back"
    }
}
