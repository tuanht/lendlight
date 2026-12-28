/// The Mac that is connected to this iMac.
public struct ConnectedMac: Equatable, Sendable {
    public enum Display: Sendable {
        /// The Mac has just connected and prepares its display, or finds out that it can't.
        case unknown
        /// The Mac sends its picture, or no picture.
        case on, off
    }

    /// `Identity.id(of:)` of its key.
    public let id: String
    /// As the Mac sent it.
    public let name: String
    public let display: Display
    /// The display is off because the Mac has no picture, and not because the user wanted that.
    public let cannotShow: Bool
    /// Its keyboard and trackpad control this iMac now.
    public let isControlling: Bool

    public init(id: String, name: String, display: Display, cannotShow: Bool = false, isControlling: Bool = false) {
        self.id = id
        self.name = name
        self.display = display
        self.cannotShow = cannotShow
        self.isControlling = isControlling
    }
}

/// What the iMac knows about its Macs, and what the menu, the menu bar icon and the window make of it.
public struct IMacOverview: Equatable, Sendable {
    /// One line of the menu.
    public enum MenuEntry: Hashable, Sendable {
        case status(String)
        case showDisplay(String, id: String)
        case stopControl(String, id: String)
        case problem(String)
    }

    public var approved: [Peer] = []
    public var connected: ConnectedMac?
    public var isLocalNetworkRefused = false
    /// Nil until the first look.
    public var hasCable: Bool?
    /// Of the built-in screen. Nil without one.
    public var screenSize: DisplaySize?
    /// Automatic brightness should be on again, but macOS didn't do it.
    public var needsAutomaticBrightness = false
    /// By the `id` of each Mac that asked to control this iMac: whether it may.
    public var controlAnswers: [String: Bool] = [:]
    /// Whether macOS lets this app play the input of a Mac.
    public var isAccessibilityAllowed = true

    public init() {}

    /// One for each approved Mac.
    public var macs: [MacLink] {
        approved.map { peer in
            let id = Identity.id(of: peer.publicKey)
            let mayControl = controlAnswers[id]
            guard let connected, connected.id == id else {
                return MacLink(id: id, name: peer.name, state: .notConnected, mayControl: mayControl)
            }
            let state: MacLink.State = connected.isControlling ? .controlling : connected.display == .off ? .displayOff : .displayOn
            return MacLink(id: id, name: connected.name, state: state, mayControl: mayControl)
        }
    }

    /// What to do while no Mac is approved.
    public var emptyText: String {
        hasCable == false ? "Connect the Thunderbolt cable." : "Open Lendlight on your Mac and click Connect display."
    }

    /// While a Mac is connected, the others are left out.
    public var menu: [MenuEntry] {
        let macs = macs, connected = macs.filter { $0.state != .notConnected }
        var entries = (connected.isEmpty ? macs : connected).flatMap { mac -> [MenuEntry] in
            let show = MenuEntry.showDisplay("Show \(PeerName.shown(mac.name))'s screen", id: mac.id)
            let stop = MenuEntry.stopControl("Stop \(PeerName.shown(mac.name)) controlling this iMac", id: mac.id)
            return [.status(mac.menu)] + (mac.action == .showDisplay ? [show] : []) + (mac.state == .controlling ? [stop] : [])
        }
        if macs.isEmpty { entries.append(.status(emptyText)) }
        if isLocalNetworkRefused {
            entries.append(.problem("Allow Local Network…"))
        } else if showsAccessibility, !isAccessibilityAllowed {
            entries.append(.problem("Allow Accessibility…"))
        } else if needsAutomaticBrightness {
            entries.append(.problem("Turn on automatic brightness in Display settings"))
        }
        return entries
    }

    public var notes: [IMacNote] {
        var notes: [IMacNote] = []
        if isLocalNetworkRefused { notes.append(.localNetwork) }
        if let connected, connected.cannotShow { notes.append(.noPicture(name: connected.name)) }
        if let screenSize, screenSize != DisplaySizes.standard { notes.append(.displaySize) }
        if needsAutomaticBrightness { notes.append(.automaticBrightness) }
        return notes
    }

    public var isControlled: Bool { connected?.isControlling ?? false }

    /// The permission matters only once a Mac may control this iMac.
    public var showsAccessibility: Bool { macs.contains { $0.mayControl == true } }

    /// Something is in the way of the picture.
    public var isPictureStopped: Bool { connected?.cannotShow ?? isLocalNetworkRefused }

    /// Read by VoiceOver.
    public var iconDescription: String {
        guard let connected else { return "Lendlight, not connected" }
        if connected.isControlling { return "Lendlight, controlled by \(PeerName.shown(connected.name))" }
        return connected.display == .off ? "Lendlight, display off" : "Lendlight, connected"
    }

    public var opensWindowAtLaunch: Bool { approved.isEmpty }

    public func hasNewApproval(since before: IMacOverview) -> Bool {
        approved.contains { peer in !before.approved.contains { $0.publicKey == peer.publicKey } }
    }

    /// For VoiceOver: what the window says now and didn't say before.
    public func announcements(since before: IMacOverview) -> [String] {
        let isEmptyTextNew = macs.isEmpty && (!before.macs.isEmpty || before.emptyText != emptyText)
        return macs.filter { !before.macs.contains($0) }.map(\.menu) + (isEmptyTextNew ? [emptyText] : [])
            + notes.filter { !before.notes.contains($0) }.map(\.text)
    }
}
