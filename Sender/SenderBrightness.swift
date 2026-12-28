import AppKit
import CableCore

/// The Mac's part of the iMac's brightness: sends the presses of the brightness keys while the pointer is on the iMac, and
/// this Mac's own level if the user wants the iMac to follow it.
@MainActor
final class SenderBrightness {
    /// Whether the codes 144 and 145 count too, which some keyboards may send as ordinary keys. macOS then passes every typed
    /// key through this app, so it stays off as long as no keyboard needs it.
    private static let watchesOrdinaryKeys = false

    private static let followKey = "followMacBook", unreadableKey = "unreadableBrightness"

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
                setup.connected(knownUnreadable: unreadable.contains(Identity.id(of: iMac)))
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
        news.follow(isOn)
        setup.switched(isOn: isOn).forEach(send)
        update()
    }

    /// The button under the switch.
    func resolve() {
        if situation == .paused { news.followAgain() } else { setup.showHow() }
        update()
    }

    func toggleSettings() {
        setup.toggleSettings().forEach(send)
        update()
    }

    func dismissSheet() {
        setup.dismiss().forEach(send)
        if setup.knownUnreadable, let iMac {
            settings.set(Array(unreadable.union([Identity.id(of: iMac)])).sorted(), forKey: Self.unreadableKey)
        }
        update()
    }

    func windowClosed() {
        setup.windowClosed().forEach(send)
        update()
    }

    func forget(_ id: String) {
        guard unreadable.contains(id) else { return }
        settings.set(unreadable.subtracting([id]).sorted(), forKey: Self.unreadableKey)
    }

    private var unreadable: Set<String> { Set(settings.stringArray(forKey: Self.unreadableKey) ?? []) }

    // MARK: Levels and keys

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func update() {
        if isDisplayOn || controlsIMac {
            // This also keeps macOS from slowing down the timers here.
            keys.start()
        } else {
            keys.stop()
        }
        news.isWatching ? source.start() : source.stop()
        sendNews()
        onChange?()
    }

    private func read(_ level: Double?) {
        news.read(level: level, isLidClosed: BrightnessSource.isLidClosed ?? false, at: Self.now)
        sendNews()
    }

    private func sendNews() {
        news.messages(at: Self.now).forEach(send)
        lookTimer?.invalidate()
        lookTimer = nil
        let now = Self.now
        guard let next = news.nextTime(after: now) else { return }
        let timer = Timer(timeInterval: next - now, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.source.look() } }
        RunLoop.main.add(timer, forMode: .common)
        lookTimer = timer
    }

    private func decided(_ decision: BrightnessKeyRouter.Decision) {
        switch decision {
        case .step(let count, let fine):
            // The connection can have ended since the press.
            guard isDisplayOn || controlsIMac else { return }
            send(.step(count: count, fine: fine))
        case .passFromMacBook where news.isWatching:
            news.keyPressed(at: Self.now)
            source.look()
        case .pass, .passFromMacBook, .swallow:
            break
        }
    }
}
