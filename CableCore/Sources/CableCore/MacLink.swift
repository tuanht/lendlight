/// One approved Mac as the iMac shows it.
public struct MacLink: Equatable, Identifiable, Sendable {
    public enum State: Sendable { case notConnected, displayOn, displayOff, controlling }

    /// The button in the window.
    public enum Action: Sendable {
        case showDisplay, hideDisplay

        public var title: String {
            switch self {
            case .showDisplay: "Show its screen"
            case .hideDisplay: "Disconnect display"
            }
        }
    }

    public var id: String
    /// As the Mac sent it.
    public var name: String
    public var state: State
    /// The user's answer whether it may control this iMac. Nil if it never asked.
    public var mayControl: Bool?

    public init(id: String, name: String, state: State, mayControl: Bool? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.mayControl = mayControl
    }

    /// The line in the menu.
    public var menu: String {
        let text = switch state {
        case .notConnected: "not connected"
        case .displayOn: "connected"
        case .displayOff: "display off"
        case .controlling: "controlling this iMac"
        }
        return "\(PeerName.shown(name)): \(text)"
    }

    /// The second line in the window.
    public var detail: String {
        switch state {
        case .notConnected: "Not connected"
        case .displayOn: "Connected"
        case .displayOff: "Connected · display off"
        case .controlling: "Controlling this iMac"
        }
    }

    public var action: Action? {
        switch state {
        case .notConnected: nil
        case .displayOn: .hideDisplay
        // The display is off while the Mac controls the iMac.
        case .displayOff, .controlling: .showDisplay
        }
    }
}

/// Something that the iMac's user should know, shown at the top of the window.
public enum IMacNote: Equatable, Sendable {
    case localNetwork
    /// `name` as the Mac sent it.
    case noPicture(name: String)
    case displaySize, automaticBrightness

    public var text: String {
        switch self {
        case .localNetwork: "Your Mac can't find this iMac. Allow Lendlight Display under Local Network."
        case .noPicture(let name):
            "\(PeerName.shown(name)) can't show its screen. Allow Screen Recording there. "
                + "If it has no other screen, plug one in or use Screen Sharing."
        case .displaySize: "Set this iMac's display to Default for a sharp picture."
        case .automaticBrightness: "Turn on automatic brightness in Display settings."
        }
    }

    /// Opens the page of System Settings that solves it. Nil if that is up to the Mac.
    public var button: String? {
        switch self {
        case .localNetwork: "Open Settings…"
        case .noPicture: nil
        case .displaySize, .automaticBrightness: "Open Display Settings…"
        }
    }
}
