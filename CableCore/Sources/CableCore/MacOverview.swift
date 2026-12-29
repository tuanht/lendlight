import Foundation

/// What the Mac knows about its iMacs, and what the menu, the menu bar icon and the window make of it.
public struct MacOverview: Equatable, Sendable {
    /// An iMac that is announced now.
    public struct Found: Equatable, Sendable {
        public var id, name: String
        public var isBusy: Bool

        public init(id: String, name: String, isBusy: Bool) {
            self.id = id
            self.name = name
            self.isBusy = isBusy
        }
    }

    /// One line of the menu. `action` has no `id` when no iMac is found.
    public enum MenuEntry: Hashable, Sendable {
        case status(String)
        case action(LinkAction, id: String)
        /// Begin to control the connected iMac.
        case control
        case problem(MacProblem)
    }

    /// What a new state means for the approved iMacs.
    public struct Changes: Equatable, Sendable {
        public var hasNewApproval: Bool
        /// The old entries of reinstalled iMac apps, by `id`.
        public var replaced: [String]

        public init(hasNewApproval: Bool = false, replaced: [String] = []) {
            self.hasNewApproval = hasNewApproval
            self.replaced = replaced
        }
    }

    public var found: [Found] = []
    public var approved: [Peer] = []
    public var isLocalNetworkRefused = false
    /// Nil until the first look.
    public var hasCable: Bool?
    /// The user disconnected the display.
    public var isPaused = false
    /// The iMac that `connection` is about.
    public var id: String?
    public var connection = IMacLink.Connection.none
    public var picture = IMacLink.Picture.on
    public var size = DisplaySizes.standard
    /// Whether Screen Recording is allowed.
    public var isCaptureAllowed = true
    /// Following this Mac's brightness.
    public var following = FollowSituation.off
    /// Sharing the keyboard and trackpad.
    public var sharing = SharingSituation.off
    /// This Mac's keyboard and trackpad control the iMac now.
    public var isControlling = false

    public init() {}

    /// The approved ones, then the others that are found.
    public var iMacs: [IMacLink] {
        let known = approved.map { link(Identity.id(of: $0.publicKey), $0.name, isApproved: true) }
        let ids = Set(known.map(\.id))
        return known + found.filter { !ids.contains($0.id) }.map { link($0.id, $0.name, isApproved: false) }
    }

    /// For the time without any iMac.
    public var searchStatus: LinkStatus { link("", "", isApproved: false).status }

    /// If none is found, all of them have the same status, without a name.
    public var menu: [MenuEntry] {
        let here = iMacs.filter { [.found, .busy].contains($0.search) }
        let shown = here.isEmpty ? [("", searchStatus)] : here.map { ($0.id, $0.status) }
        return shown.flatMap { id, status in
            [.status(status.menu)] + (status.action.map { [.action($0, id: id)] } ?? [])
                + (id == self.id && isPaused && !isControlling && sharing.isReady ? [.control] : [])
        } + (MacProblem.first(of: problems).map { [.problem($0)] } ?? [])
    }

    public var problems: Set<MacProblem> {
        var problems: Set<MacProblem> = []
        if !isCaptureAllowed { problems.insert(.screenRecording) }
        if isLocalNetworkRefused { problems.insert(.localNetwork) }
        if sharing == .needsAccessibility { problems.insert(.sharingHere) }
        if sharing == .noPermissionOnIMac { problems.insert(.sharingOnIMac) }
        if following == .failed { problems.insert(.followFailed) }
        if following == .paused { problems.insert(.followPaused) }
        return problems
    }

    /// Something is in the way of the picture. Not while the user doesn't want one.
    public var isPictureStopped: Bool {
        !isPaused && (!problems.isDisjoint(with: [.screenRecording, .localNetwork]) || connection == .connected && picture != .on)
    }

    /// Read by VoiceOver.
    public var iconDescription: String {
        let links = iMacs
        guard let link = links.first(where: { $0.id == id }) ?? links.first else { return "Lendlight, \(searchStatus.menu)" }
        let name = "\(PeerName.shown(link.name)): ", menu = link.status.menu
        return "Lendlight, \(menu.hasPrefix(name) ? String(menu.dropFirst(name.count)) : menu)"
    }

    /// A reinstalled iMac app has a new key. Once that is approved, the entry with the old one is of no use.
    public func changes(since before: MacOverview) -> Changes {
        let new = approved.filter { peer in !before.approved.contains { $0.publicKey == peer.publicKey } }
        let names = Set(new.map(\.name)), here = Set(found.map(\.id))
        let replaced = approved.filter { !new.contains($0) && names.contains($0.name) }.map { Identity.id(of: $0.publicKey) }
        return Changes(hasNewApproval: !new.isEmpty, replaced: replaced.filter { !here.contains($0) })
    }

    /// For VoiceOver: the status of each iMac that has another one than before, a new problem with following, and what is new
    /// about sharing.
    public func announcements(since before: MacOverview) -> [String] {
        let old = before.statusLines
        // In steps, because older compilers give up on one long expression.
        var lines: [String] = statusLines.filter { line in !old.contains { $0 == line } }.map(\.1)
        if following.isProblem, following != before.following, let line = following.line { lines.append(line) }
        if sharing != .displayOn, sharing != before.sharing, let line = sharing.line { lines.append(line) }
        return lines
    }

    private var statusLines: [(String, String)] {
        let links = iMacs
        return links.isEmpty ? [("", searchStatus.menu)] : links.map { ($0.id, $0.status.menu) }
    }

    private func link(_ id: String, _ name: String, isApproved: Bool) -> IMacLink {
        let isCurrent = id == self.id
        // The Mac doesn't connect to a second one by itself.
        let usesAnother = !isCurrent && [.connecting, .asking, .connected, .lost].contains(connection)
        return IMacLink(id: id, name: name, isApproved: isApproved, isDisplayOff: isPaused || usesAnother,
                        isControlling: isCurrent && isControlling,
                        search: search(for: id), connection: isCurrent ? connection : .none, picture: picture, size: size)
    }

    private func search(for id: String) -> IMacLink.Search {
        if isLocalNetworkRefused { return .localNetworkRefused }
        if hasCable == false { return .noCable }
        if let entry = found.first(where: { $0.id == id }) { return entry.isBusy ? .busy : .found }
        // Bonjour can lose the entry for a moment.
        return id == self.id && [.connected, .asking].contains(connection) ? .found : .looking
    }
}
