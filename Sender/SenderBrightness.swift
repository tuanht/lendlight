import AppKit
import CableCore

/// The Mac's part of the iMac's brightness: sends the presses of the brightness keys while the pointer is on the iMac, and
/// the level that matches this Mac's screen if the user wants one brightness on both. This Mac's screen is the one that counts
/// then, so what the user changes on the iMac is set here too, and the iMac follows it.
@MainActor
final class SenderBrightness {
    /// Whether the codes 144 and 145 count too, which some keyboards may send as ordinary keys. macOS then passes every typed
    /// key through this app, so it stays off as long as no keyboard needs it.
    private static let watchesOrdinaryKeys = false

    private static let followKey = "followMacBook", unreadableKey = "unreadableBrightness", pausedKey = "pausedFollowing"

    /// Something that the window shows has changed.
    var onChange: (() -> Void)?

    private(set) var isFollowing: Bool
    var sheet: BrightnessSetup.Sheet? { setup.sheet }

    private let send: (BrightnessMessage) -> Void
    private let settings: UserDefaults
    private let asksForPermission: Bool
    private let source = BrightnessSource()
    private let keys = BrightnessKeys(iMac: { VirtualDisplay.presentID }, withOrdinaryKeys: watchesOrdinaryKeys)
    private var news = SourceNews()
    private var setup = BrightnessSetup()
    /// Nil until this Mac's screen was read, and if macOS doesn't tell its light. Both get the same level then.
    private var scale: LightScale?
    private var hasReadScale = false
    /// The connected one, if it takes `brightness` messages.
    private var iMac: Data?
    private var isDisplayOn = false
    private var controlsIMac = false
    private var lookTimer: Timer?
    /// The iMac's app is too old for `brightness` messages.
    private var isOutdated = false

    /// `asksForPermission` shows macOS's question about Accessibility once, after the first connection.
    init(settings: UserDefaults, asksForPermission: Bool, send: @escaping (BrightnessMessage) -> Void) {
        self.settings = settings
        self.asksForPermission = asksForPermission
        self.send = send
        isFollowing = settings.object(forKey: Self.followKey) as? Bool ?? BrightnessDefaults.followMacBook
        news.follow(isFollowing)
        source.onReading = { [weak self] level, _ in self?.read(level) }
        keys.onDecision = { [weak self] in self?.decided($0) }
    }

    var situation: FollowSituation {
        let display = PanelBrightness.builtInDisplay(), isLidClosed = BrightnessSource.isLidClosed
        return FollowSituation(
            isOn: isFollowing, hasScreen: display != nil || isLidClosed != nil,
            isAvailable: PanelBrightness.canReadLevel && display.map { PanelBrightness.level($0) != nil } ?? true,
            isOutdated: isOutdated, isLidClosed: isLidClosed ?? false, automatic: setup.automatic, following: setup.following,
            mayTurnOnAgain: setup.mayTurnOnAgain)
    }

    // MARK: The connection

    func handle(_ event: SenderRun.BrightnessEvent) {
        switch event {
        case .ready(let iMac, let isDisplayOn):
            if iMac != self.iMac {
                self.iMac = iMac
                let id = Identity.id(of: iMac)
                setup.connected(knownUnreadable: ids(Self.unreadableKey).contains(id), isPaused: ids(Self.pausedKey).contains(id))
                if asksForPermission, !Permission.accessibility.isAllowed { Permission.accessibility.askOnce() }
            }
            self.isDisplayOn = isDisplayOn
            if isDisplayOn {
                news.connected()
            } else {
                news.disconnected()
                setup.pictureEnded()
            }
        case .received(.state(let automatic, let following)):
            setup.received(automatic: automatic, following: following).forEach(send)
        case .received(.changed(let level)):
            share { [scale] _ in scale?.macBookLevel(forIMac: level) ?? level }
        case .received(.hideSettings):
            setup.iMacShowsPicture()
        case .received:
            break
        case .outdated(let isOutdated):
            self.isOutdated = isOutdated
        case .ended:
            iMac = nil
            isOutdated = false
            isDisplayOn = false
            news.disconnected()
            setup.disconnected()
        case .asleep(let isAsleep):
            isAsleep ? news.slept() : news.woke()
        }
        update()
    }

    /// This Mac's keyboard and trackpad control the iMac now, or not any more. The brightness keys go along.
    func controls(_ isOn: Bool) {
        controlsIMac = isOn
        keys.controlsIMac = isOn
        update()
    }

    // MARK: The user

    func follow(_ isOn: Bool) {
        guard isOn != isFollowing else { return }
        isFollowing = isOn
        settings.set(isOn, forKey: Self.followKey)
        // Also for the iMacs that aren't connected now.
        settings.removeObject(forKey: Self.pausedKey)
        news.follow(isOn)
        setup.switched(isOn: isOn).forEach(send)
        update()
    }

    /// The button under the switch.
    func resolve() {
        if situation == .paused { setup.followAgain() } else { setup.showHow() }
        update()
    }

    func toggleSettings() {
        setup.toggleSettings().forEach(send)
        update()
    }

    func dismissSheet() {
        setup.dismiss().forEach(send)
        if setup.knownUnreadable, let iMac { note(Identity.id(of: iMac), true, in: Self.unreadableKey) }
        update()
    }

    func windowClosed() {
        setup.windowClosed().forEach(send)
        update()
    }

    func forget(_ id: String) {
        // Its connection may still end, and nothing should be noted for it again until then.
        if let iMac, Identity.id(of: iMac) == id { setup.followAgain() }
        note(id, false, in: Self.unreadableKey)
        note(id, false, in: Self.pausedKey)
    }

    private func ids(_ key: String) -> Set<String> { Set(settings.stringArray(forKey: key) ?? []) }

    private func note(_ id: String, _ isIn: Bool, in key: String) {
        let old = ids(key), new = isIn ? old.union([id]) : old.subtracting([id])
        if new != old { settings.set(new.sorted(), forKey: key) }
    }

    // MARK: Levels and keys

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func update() {
        if isDisplayOn || controlsIMac {
            // This also keeps macOS from slowing down the timers here.
            keys.start()
        } else {
            keys.stop()
        }
        if let iMac { note(Identity.id(of: iMac), setup.isPaused, in: Self.pausedKey) }
        news.pause(setup.isPaused)
        news.isWatching ? source.start() : source.stop()
        sendNews()
        onChange?()
    }

    private func matching(_ level: Double) -> Double { scale?.iMacLevel(forMacBook: level) ?? level }

    private func read(_ level: Double?) {
        if level == nil {
            hasReadScale = false
        } else if !hasReadScale {
            hasReadScale = true
            scale = PanelBrightness.nits().flatMap(LightScale.init)
            if scale == nil { log("macOS doesn't tell how much light this Mac's screen gives, so the iMac gets the same level") }
        }
        news.read(level: level, isLidClosed: BrightnessSource.isLidClosed ?? false, at: Self.now)
        sendNews()
    }

    private func sendNews() {
        for message in news.messages(at: Self.now) {
            if case .source(let level, let byKey) = message {
                send(.source(level: matching(level), byKey: byKey))
            } else {
                send(message)
            }
        }
        lookTimer?.invalidate()
        lookTimer = nil
        let now = Self.now
        guard let next = news.nextTime(after: now) else { return }
        let timer = Timer(timeInterval: next - now, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.source.look() } }
        RunLoop.main.add(timer, forMode: .common)
        lookTimer = timer
    }

    /// Sets this Mac's own screen after the user changed the iMac's, but only while the iMac follows. `level` gets the present one.
    /// `isSet` gets the new one before the iMac hears of it, or nil.
    private func share(_ level: (Double) -> Double, isSet: (Double?) -> Void = { _ in }) {
        guard news.isWatching, setup.following == .following, let display = PanelBrightness.builtInDisplay(),
              let present = PanelBrightness.level(display) else { return isSet(nil) }
        let new = BrightnessPolicy.inRange(level(present))
        guard PanelBrightness.setLevel(new, display) else {
            log("macOS refused a level for this Mac's screen")
            return isSet(nil)
        }
        isSet(new)
        news.keyPressed(at: Self.now)
        source.look()
    }

    private func decided(_ decision: BrightnessKeyRouter.Decision) {
        switch decision {
        case .step(let count, let fine):
            // The connection can have ended since the press.
            guard isDisplayOn || controlsIMac else { return }
            share { BrightnessPolicy.stepped(by: count, isFine: fine, from: BrightnessPolicy.inRange($0)) } isSet: {
                send(.step(count: count, fine: fine, level: $0.map(matching)))
            }
        case .passFromMacBook where news.isWatching:
            news.keyPressed(at: Self.now)
            source.look()
        case .pass, .passFromMacBook, .swallow:
            break
        }
    }
}
