import CableCore
import Foundation

/// The state behind the menu and the window. It passes clicks on to `SenderRun`, and decides nothing about connections.
@MainActor
final class SenderModel: ObservableObject {
    @Published private(set) var overview = MacOverview()
    @Published private(set) var opensAtLogin = false
    @Published private(set) var loginNeedsApproval = false
    /// Whether macOS has asked for Screen Recording before.
    @Published private(set) var askedForScreenRecording = false
    @Published private(set) var isAccessibilityAllowed = false
    @Published private(set) var isFollowing = false
    @Published private(set) var isSharing = false
    /// The instructions for the iMac's automatic brightness.
    @Published private(set) var isSetupOpen = false
    /// The last one stays, because it is still seen while it closes.
    @Published private(set) var setupSheet = BrightnessSetup.Sheet(isUnreadable: false, isShowingSettings: false)
    /// The iMac is about to hide the picture of this display, so no window should stay there.
    var onHidingPicture: ((CGDirectDisplayID) -> Void)?

    /// One for each approved or found iMac.
    var iMacs: [IMacLink] { overview.iMacs }
    var problems: Set<MacProblem> { overview.problems }
    /// Not `@Published`, so that only `PerformanceRows` hears of the numbers.
    let performance = PerformanceModel()

    private let run: SenderRun
    private let brightness: SenderBrightness
    private let sharing: SenderSharing
    private let loginItem: LoginItem
    /// The first status only tells what was approved before.
    private var hasStatus = false

    /// `run` has to start with `SenderSharing.isOn(in:)` of the same `settings`.
    init(_ run: SenderRun, loginItem: LoginItem, settings: UserDefaults = .standard, sharing system: SharingSystem = SharingSystem()) {
        self.run = run
        self.loginItem = loginItem
        brightness = SenderBrightness(settings: settings, asksForPermission: true) { run.send($0) }
        sharing = SenderSharing(settings: settings, system: system)
        brightness.onChange = { [weak self] in self?.refresh() }
        sharing.onChange = { [weak self] in self?.refresh() }
        sharing.onControl = { [brightness] in brightness.controls($0) }
        sharing.onConnectDisplay = { [weak self] in
            guard let self, let id = self.overview.id else { return }
            self.perform(.connect, on: id)
        }
        refresh()
    }

    func start() {
        run.onChange = { [weak self] status in
            // Not a task for each, because they have to arrive in order.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(status) } }
        }
        run.onBrightness = { [brightness] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { brightness.handle(event) } }
        }
        run.onInput = { [sharing] in sharing.handle($0) }
        run.onPerformance = { [performance] numbers in
            DispatchQueue.main.async { MainActor.assumeIsolated { performance.performance = numbers } }
        }
        sharing.start()
        run.start()
    }

    /// Calls `done` on any thread when the connection is closed and the virtual display is gone.
    func stop(done: @escaping () -> Void) {
        // First, because everything after it can take a while.
        sharing.stop()
        run.stop(done: done)
    }

    func perform(_ action: LinkAction, on id: String) {
        switch action {
        case .openLocalNetwork:
            SettingsPage.localNetwork.open()
        case .openNetwork:
            SettingsPage.network.open()
        case .connect, .tryAgain:
            if !Permission.screenRecording.isAllowed { Permission.screenRecording.askOnce() }
            run.handle(.userConnect(id: id))
        case .disconnect:
            run.handle(.userDisconnect)
        case .cancel:
            run.handle(.cancel)
        case .allowScreenRecording:
            Permission.screenRecording.request()
        }
        refresh()
    }

    /// Disconnects from the iMac and removes its key.
    func forget(_ id: String) {
        run.forget(id)
        brightness.forget(id)
    }

    func allowScreenRecording() {
        Permission.screenRecording.request()
        refresh()
    }

    func allowAccessibility() {
        Permission.accessibility.request()
        refresh()
    }

    func share(_ isOn: Bool) {
        sharing.share(isOn)
        run.handle(.sharing(isOn: isOn))
    }

    /// Does nothing while already controlling.
    func startControl() { sharing.startControl() }

    func follow(_ isOn: Bool) { brightness.follow(isOn) }

    /// The button under the switch for following.
    func resolveFollowing() { brightness.resolve() }

    func toggleIMacSettings() {
        if !setupSheet.isShowingSettings, let display = VirtualDisplay.presentID { onHidingPicture?(display) }
        brightness.toggleSettings()
    }

    func dismissSetupSheet() { brightness.dismissSheet() }
    func windowClosed() { brightness.windowClosed() }

    func openAtLogin(_ on: Bool) {
        loginItem.set(on)
        refresh()
    }

    /// Reads what can change in System Settings without a word.
    func refresh() {
        // Each assignment draws the window again.
        let isAllowed = Permission.screenRecording.isAllowed
        if overview.isCaptureAllowed != isAllowed { overview.isCaptureAllowed = isAllowed }
        let wasAsked = Permission.screenRecording.wasAsked
        if askedForScreenRecording != wasAsked { askedForScreenRecording = wasAsked }
        let isAccessible = Permission.accessibility.isAllowed
        if isAccessibilityAllowed != isAccessible { isAccessibilityAllowed = isAccessible }
        let situation = brightness.situation
        if overview.following != situation { overview.following = situation }
        if overview.sharing != sharing.situation { overview.sharing = sharing.situation }
        if overview.isControlling != sharing.isControlling { overview.isControlling = sharing.isControlling }
        if isSharing != sharing.isOn { isSharing = sharing.isOn }
        if isFollowing != brightness.isFollowing { isFollowing = brightness.isFollowing }
        if let sheet = brightness.sheet, sheet != setupSheet { setupSheet = sheet }
        if isSetupOpen != (brightness.sheet != nil) { isSetupOpen.toggle() }
        if opensAtLogin != loginItem.isOn { opensAtLogin = loginItem.isOn }
        if loginNeedsApproval != loginItem.needsApproval { loginNeedsApproval = loginItem.needsApproval }
    }

    func update(_ status: SenderRun.Status) {
        var next = overview
        next.found = status.receivers.map {
            MacOverview.Found(id: $0.id, name: $0.name, isBusy: $0.state == Announcement.State.busy.rawValue)
        }
        next.approved = status.approved
        next.isLocalNetworkRefused = status.problem == .localNetworkRefused
        next.hasCable = status.hasCable
        next.isPaused = status.isPaused
        next.id = status.id
        next.connection = status.connection
        next.picture = status.picture
        next.size = status.size
        next.isCaptureAllowed = Permission.screenRecording.isAllowed
        let changes = next.changes(since: overview)
        if next != overview { overview = next }
        defer { hasStatus = true }
        guard hasStatus else { return }
        changes.replaced.forEach(run.forget)
        if changes.hasNewApproval {
            if !isDebugBuild { loginItem.turnOnOnce() }
            refresh()
        }
    }
}
