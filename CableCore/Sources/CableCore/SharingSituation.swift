/// What the main window says under "Share keyboard and trackpad".
public enum SharingSituation: Equatable, Sendable {
    case off, needsAccessibility
    /// Also while no iMac is connected.
    case displayOn
    /// Control can begin. The pointer goes over at this edge.
    case ready(ScreenEdge)
    /// The iMac asks its user.
    case asking
    /// The iMac's user doesn't allow it, or not any more.
    case refused
    case noPermissionOnIMac
    /// The connected iMac has an app that takes no input.
    case outdated

    /// `answer` is the iMac's last one, while the connection is for input. `mayBegin` is whether control can begin on this Mac's side.
    public init(isOn: Bool, isAllowed: Bool, isOutdated: Bool, answer: InputReadiness?, mayBegin: Bool, edge: ScreenEdge) {
        if !isOn {
            self = .off
        } else if !isAllowed {
            self = .needsAccessibility
        } else if isOutdated {
            self = .outdated
        } else {
            switch answer {
            case .ready: self = mayBegin ? .ready(edge) : .displayOn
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
        case .asking: "Click Allow on the iMac."
        case .refused: "Turned off on the iMac. Turn it on there in Lendlight Display."
        case .noPermissionOnIMac: "On the iMac, allow Lendlight Display under Accessibility."
        case .outdated: "Update Lendlight Display on the iMac to use this."
        }
    }

    /// A permission is missing. The menu names it too.
    public var isProblem: Bool { self == .needsAccessibility || self == .noPermissionOnIMac }

    public var isReady: Bool { if case .ready = self { true } else { false } }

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
