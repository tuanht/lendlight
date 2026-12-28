import Foundation

/// Decides when the Mac connects, tries again, shows its picture, and removes the virtual display.
/// The app reports what happens and carries out the commands, in their order.
public struct ConnectionPolicy: Sendable {
    public enum Event: Equatable, Sendable {
        /// An iMac announces that it is `ready`. Report it again whenever something may have changed, but after
        /// `Command.retry` only when its time is over. `id` as announced.
        case found(id: String, trusted: Bool)
        /// The connection ended, after the iMac had allowed it or while it asked its user.
        case lost
        /// The iMac allowed the connection.
        case connected
        /// The connection has lasted for `timeToLast`.
        case lasted
        /// A try ended before the iMac allowed anything or asked its user.
        case failed
        case userConnect(id: String)
        case userDisconnect
        /// The user removed the iMac from the approved ones. It connects again only after a click.
        case userForget(id: String)
        /// The Mac or its displays.
        case woke
        /// Whether this Mac has a screen besides the virtual display.
        case otherScreens(present: Bool)
        /// The user stopped waiting for the connection.
        case cancel
        /// Only from an iMac that proved its key. Anybody else could stop the Mac from connecting to the real one, so
        /// a refusal without a proof is `failed`.
        case refused(Reason)
        /// Whether Screen Recording is allowed. Counts as allowed until the app says otherwise.
        case mayCapture(Bool)
        /// macOS didn't create the virtual display, or ended its capture.
        case captureFailed
        /// Whether the user shares the keyboard and trackpad with the iMac.
        case sharing(isOn: Bool)
    }

    public enum Mode: Equatable, Sendable {
        case display
        /// The keyboard and trackpad can control the iMac, which shows its own desktop. Only while the display is paused.
        case input
        /// Connected without a picture. The iMac shows its own desktop.
        case idle
    }

    public enum Command: Equatable, Sendable {
        case connect(id: String)
        /// Ends the connection, or the try.
        case disconnect
        /// Report no `found` before this time is over, and then look again.
        case retry(after: TimeInterval)
        /// `keepDisplay` and `use(.display)` call it off.
        case removeDisplay(after: TimeInterval)
        case keepDisplay
        case use(Mode)
        /// Remove the iMac from the approved ones.
        case forget(id: String)
        case none
    }

    private enum Link: Sendable { case none, connecting, connected }

    /// A fault can end each connection soon after the iMac allowed it, so only one that lasts ends a row of failures.
    public static let timeToLast: TimeInterval = 10
    private static let retryDelays: [TimeInterval] = [0.5, 1, 2, 5]
    /// How long the virtual display stays without a connection, so that windows don't move at once.
    private static let displayPatience: TimeInterval = 10

    /// The user disconnected the display. Save it, so that it survives a restart.
    public private(set) var isPaused: Bool
    /// The user has just clicked for the present connection, so the iMac may ask its own user.
    public var mayAsk: Bool { clicked != nil && clicked == target }

    private var sharesInput: Bool
    private var link = Link.none
    /// The iMac of the present or the last connection.
    private var target: String?
    /// The user clicked for this iMac, and it has neither answered nor asked since.
    private var clicked: String?
    private var trusted: Set<String> = []
    /// They refused, so only a click connects to them again.
    private var needClick: Set<String> = []
    /// In a row, with the connections that didn't last.
    private var failures = 0
    private var hasOtherScreen = true
    private var isCaptureAllowed = true
    /// Set while the virtual display isn't needed: how long it stays when there is another screen.
    private var displayLeaves: TimeInterval?

    public init(isPaused: Bool = false, sharesInput: Bool = false) {
        self.isPaused = isPaused
        self.sharesInput = sharesInput
    }

    /// Gives `none` alone when there is nothing to do.
    public mutating func handle(_ event: Event) -> [Command] {
        let commands = commands(for: event)
        return commands.isEmpty ? [.none] : commands
    }

    private mutating func commands(for event: Event) -> [Command] {
        switch event {
        case .found(let id, let isTrusted):
            if isTrusted { trusted.insert(id) } else { trusted.remove(id) }
            guard link == .none, mayConnect(to: id) else { return [] }
            return [connect(to: id)]
        case .connected:
            link = .connected
            clicked = nil
            if let target { trusted.insert(target) }
            return [useWantedMode()]
        case .lasted:
            if link == .connected { failures = 0 }
            return []
        case .failed:
            link = .none
            return retry()
        case .lost:
            link = .none
            clicked = nil
            // The 10 seconds don't start again when the display already waits for its end.
            return (displayLeaves == nil ? [leaveDisplay(after: Self.displayPatience)] : []) + retry()
        case .refused(let reason):
            return refused(reason)
        case .woke:
            failures = 0
            if link == .connected {
                // The display may just have gone to sleep when the capture failed.
                return displayLeaves != nil && !isPaused && isCaptureAllowed ? [useWantedMode()] : []
            }
            return link == .none && mayConnectToTarget ? [.retry(after: 0)] : []
        case .userConnect(let id):
            return userConnect(to: id)
        case .userDisconnect:
            return userDisconnect()
        case .userForget(let id):
            return userForget(id)
        case .cancel:
            return cancel()
        case .otherScreens(let isPresent):
            return otherScreens(isPresent)
        case .mayCapture(let isAllowed):
            guard isAllowed != isCaptureAllowed else { return [] }
            isCaptureAllowed = isAllowed
            guard link == .connected, !isPaused else { return [] }
            return isAllowed ? [useWantedMode()] : [leaveDisplay(after: 0), .use(.idle)]
        case .captureFailed:
            return [leaveDisplay(after: 0)] + (link == .connected ? [.use(isPaused ? pausedMode : .idle)] : [])
        case .sharing(let isOn):
            return sharing(isOn)
        }
    }

    // MARK: Connecting

    /// A paused Mac still connects to share its input. One with no other screen does so in any case, because the iMac is
    /// the only way to its picture.
    private var staysAway: Bool { isPaused && hasOtherScreen && !sharesInput }

    private func mayConnect(to id: String) -> Bool {
        !staysAway && !needClick.contains(id) && (trusted.contains(id) || clicked == id)
    }

    private var mayConnectToTarget: Bool { target.map(mayConnect) ?? !staysAway }

    private mutating func connect(to id: String) -> Command {
        link = .connecting
        target = id
        return .connect(id: id)
    }

    private mutating func retry() -> [Command] {
        guard mayConnectToTarget else { return [] }
        defer { failures += 1 }
        return [.retry(after: Self.retryDelays[min(failures, Self.retryDelays.count - 1)])]
    }

    private mutating func userConnect(to id: String) -> [Command] {
        isPaused = false
        needClick.remove(id)
        failures = 0
        if link == .connected, target == id { return [useWantedMode()] }
        clicked = id
        if link == .connecting, target == id { return [] }
        var commands: [Command] = link == .none ? [] : [.disconnect]
        // If the other iMac can't be reached, nothing else would remove the display.
        if link == .connected, displayLeaves == nil { commands.append(leaveDisplay(after: Self.displayPatience)) }
        return commands + [connect(to: id)]
    }

    private mutating func refused(_ reason: Reason) -> [Command] {
        link = .none
        clicked = nil
        // An iMac in use announces when it is free again.
        guard reason != .busy, let target else { return [] }
        needClick.insert(target)
        guard reason == .unknown else { return [] }
        trusted.remove(target)
        return [.forget(id: target)]
    }

    // MARK: Disconnecting

    private mutating func userDisconnect() -> [Command] {
        isPaused = true
        if staysAway { return endConnection() }
        // The click was for the display, so an iMac that isn't approved must not get the input instead.
        if hasOtherScreen, link != .connected {
            clicked = nil
            if link == .connecting, !mayConnectToTarget { return endConnection() }
        }
        return [leaveDisplay(after: 0)] + (link == .connected ? [.use(pausedMode)] : [])
    }

    private mutating func sharing(_ isOn: Bool) -> [Command] {
        guard isOn != sharesInput else { return [] }
        sharesInput = isOn
        guard isPaused else { return [] }
        if staysAway { return link == .none ? [] : endConnection() }
        switch link {
        case .connected: return [.use(pausedMode)]
        case .connecting: return []
        case .none: return mayConnectToTarget ? [.retry(after: 0)] : []
        }
    }

    private mutating func endConnection() -> [Command] {
        let wasActive = link != .none
        link = .none
        clicked = nil
        return (wasActive ? [.disconnect] : []) + [leaveDisplay(after: 0)]
    }

    private mutating func userForget(_ id: String) -> [Command] {
        trusted.remove(id)
        if clicked == id { clicked = nil }
        // The display of a lost connection may still wait for its end.
        guard target == id, link != .none || displayLeaves != nil else { return [] }
        return endConnection()
    }

    private mutating func cancel() -> [Command] {
        // For an approved iMac, the Mac would otherwise connect again at once.
        if let target, trusted.contains(target) { isPaused = true }
        // The iMac may have allowed it just before the click. A display can also still wait for its end.
        if link == .connected || displayLeaves != nil { return endConnection() }
        defer {
            link = .none
            clicked = nil
        }
        return link == .none ? [] : [.disconnect]
    }

    // MARK: The virtual display

    /// What the connection is for while the display is paused.
    private var pausedMode: Mode { sharesInput ? .input : .idle }

    private mutating func useWantedMode() -> Command {
        guard !isPaused else { return .use(pausedMode) }
        guard isCaptureAllowed else { return .use(.idle) }
        displayLeaves = nil
        return .use(.display)
    }

    private mutating func leaveDisplay(after time: TimeInterval) -> Command {
        displayLeaves = time
        return hasOtherScreen ? .removeDisplay(after: time) : .keepDisplay
    }

    private mutating func otherScreens(_ isPresent: Bool) -> [Command] {
        guard isPresent != hasOtherScreen else { return [] }
        hasOtherScreen = isPresent
        if staysAway, link != .none { return endConnection() }
        return displayLeaves.map { [leaveDisplay(after: $0)] } ?? []
    }
}
