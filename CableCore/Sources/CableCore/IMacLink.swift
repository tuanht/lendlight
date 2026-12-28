/// One iMac as the Mac shows it. The same state gives the line in the menu, and the line and the button in the window.
public struct IMacLink: Equatable, Identifiable, Sendable {
    public enum Search: Sendable { case localNetworkRefused, noCable, looking, found, busy }
    /// `connecting` also between two tries, and `lost` until it is connected again.
    public enum Connection: Equatable, Sendable { case none, asking, connecting, connected, lost, refused(Reason) }
    public enum Picture: Sendable { case on, notAllowed, failed }

    public var id: String
    /// As the iMac sent it.
    public var name: String
    /// `isDisplayOff` means that the user disconnected the display.
    public var isApproved, isDisplayOff, isControlling: Bool
    public var search: Search
    public var connection: Connection
    public var picture: Picture
    public var size: DisplaySize

    public init(id: String, name: String, isApproved: Bool, isDisplayOff: Bool, isControlling: Bool,
                search: Search, connection: Connection, picture: Picture, size: DisplaySize) {
        self.id = id
        self.name = name
        self.isApproved = isApproved
        self.isDisplayOff = isDisplayOff
        self.isControlling = isControlling
        self.search = search
        self.connection = connection
        self.picture = picture
        self.size = size
    }

    /// The first that fits counts.
    public var status: LinkStatus {
        switch search {
        case .localNetworkRefused:
            return LinkStatus(menu: "Local network not allowed",
                              detail: "Lendlight can't look for the iMac. Allow it under Local Network.", action: .openLocalNetwork,
                              isProblem: true)
        case .noCable:
            return LinkStatus(menu: "No cable connection",
                              detail: "Connect the Thunderbolt cable. If it's already in, check Thunderbolt Bridge in Network settings.",
                              action: .openNetwork)
        case .looking:
            return LinkStatus(menu: "Looking for the iMac…",
                              detail: "Open Lendlight Display on the iMac. If it's open, check its window there.", action: nil)
        case .found, .busy:
            break
        }
        if isUsedByAnother { return status("in use", "Another computer is using this iMac.", nil) }
        if isControlling { return status("controlling", "You're controlling this iMac.", .connect) }
        if isApproved, isDisplayOff { return status("display off", "Display off", .connect) }
        return connectionStatus
    }

    /// The iMac also announces that it is busy when this Mac is the one that is connected.
    private var isUsedByAnother: Bool {
        switch connection {
        case .refused(.busy): true
        case .none, .connecting: search == .busy
        default: false
        }
    }

    private var connectionStatus: LinkStatus {
        switch connection {
        case .asking:
            return status("click Allow on the iMac", "Click Allow on the iMac. Its screen may need to be unlocked first.", .cancel)
        case .connecting:
            return connecting
        case .lost:
            return status("reconnecting…", "Reconnecting…", .disconnect)
        case .refused(.declined):
            return status("declined", "The iMac didn't allow this Mac.", .connect)
        case .refused(.version):
            return status("update needed", "Install the same version of Lendlight on both Macs.", .connect, isProblem: true)
        case .refused(.badSignature):
            return status("couldn't be verified",
                          "The iMac couldn't be verified. Try again, or forget it and connect once more.", .connect, isProblem: true)
        case .connected:
            return pictureStatus
        case .none where isApproved:
            // The Mac connects to it by itself in a moment.
            return connecting
        case .none, .refused(.unknown), .refused(.busy):
            return status("ready", "Ready. The iMac asks once before the first connection.", .connect)
        }
    }

    private var connecting: LinkStatus { status("connecting…", "Connecting…", .cancel) }

    private var pictureStatus: LinkStatus {
        switch picture {
        case .notAllowed: status("no picture", "Allow Screen Recording to show the picture.", .allowScreenRecording, isProblem: true)
        case .failed: status("no picture", "macOS couldn't start the iMac's screen.", .tryAgain, isProblem: true)
        case .on: status("connected", "Connected · \(size.width) × \(size.height)", .disconnect)
        }
    }

    private func status(_ menu: String, _ detail: String, _ action: LinkAction?, isProblem: Bool = false) -> LinkStatus {
        LinkStatus(menu: "\(PeerName.shown(name)): \(menu)", detail: detail, action: action, isProblem: isProblem)
    }
}

/// `menu` is the line in the menu, and `detail` the second line in the window.
public struct LinkStatus: Equatable, Sendable {
    public let menu, detail: String
    public let action: LinkAction?
    /// The user has to put something right first. The window then shows a warning symbol before `detail`.
    public let isProblem: Bool

    public init(menu: String, detail: String, action: LinkAction?, isProblem: Bool = false) {
        self.menu = menu
        self.detail = detail
        self.action = action
        self.isProblem = isProblem
    }
}

/// The one button that fits a status.
public enum LinkAction: Equatable, Sendable {
    case openLocalNetwork, openNetwork, connect, disconnect, cancel, allowScreenRecording, tryAgain

    public var title: String {
        switch self {
        case .openLocalNetwork: "Open Settings…"
        case .openNetwork: "Open Network Settings…"
        case .connect: "Connect display"
        case .disconnect: "Disconnect display"
        case .cancel: "Cancel"
        case .allowScreenRecording: "Allow…"
        case .tryAgain: "Try again"
        }
    }
}
