import AppKit
import CableCore
#if DISTRIBUTION
import Sparkle
#endif

/// Updates a release from GitHub, with Sparkle. A build that somebody made themselves has no updater, and asks nobody.
@MainActor
final class Updater: NSObject, ObservableObject {
    #if DISTRIBUTION
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif

    @Published private(set) var policy: UpdatePolicy
    /// For the menu, once the update has waited for long.
    @Published private(set) var menuTitle: String?
    /// Checks once a day, downloads, and installs at a quiet moment.
    @Published var isAutomatic = false {
        didSet { if isAutomatic != oldValue { applyAutomatic() } }
    }

    /// Asked once a second while an update waits.
    var isBusy: () -> Bool = { true }

    /// Asked before an update opens the app again.
    var isWindowOpen: () -> Bool = { false }

    var isWaiting: Bool { if case .waiting = policy.state { true } else { false } }
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var timer: Timer?
    /// Ends the app, replaces it and opens it again. Works again if something kept the app from quitting.
    private var install: (() -> Void)?

    override init() {
        policy = UpdatePolicy(canReplace: UpdatePolicy.canReplace(Bundle.main.bundleURL))
        super.init()
    }

    func openRelease() {
        if let url = URL(string: "https://github.com/tuanht/lendlight/releases/latest") { NSWorkspace.shared.open(url) }
    }

    /// The user doesn't want to wait for a quiet moment.
    func installNow() {
        guard let install else { return }
        log("installing the update")
        install()
    }

    #if DISTRIBUTION
    private var sparkle: SPUUpdater?
    private var hasDownloadFailed = false

    func start() {
        guard sparkle == nil, policy.state != .cannotReplace else { return }
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: self)
        let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do { try sparkle.start() } catch { return log("cannot look for updates: \(error)") }
        self.sparkle = sparkle
        readAutomatic()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification,
                                                          object: nil)
    }

    /// With Sparkle's own windows, also for errors.
    func check() { sparkle?.checkForUpdates() }

    /// Sparkle's window has a checkbox that turns off only the downloads. The app would still ask GitHub every day then.
    private func readAutomatic() {
        guard let sparkle else { return }
        isAutomatic = sparkle.automaticallyChecksForUpdates && sparkle.automaticallyDownloadsUpdates
        applyAutomatic()
    }

    private func applyAutomatic() {
        sparkle?.automaticallyChecksForUpdates = isAutomatic
        sparkle?.automaticallyDownloadsUpdates = isAutomatic
    }

    @objc private func woke() { policy.woke(uptime: ProcessInfo.processInfo.systemUptime) }

    private func ready(_ version: String, _ install: @escaping () -> Void) {
        log("version \(version) is ready")
        self.install = install
        policy.setBusy(isBusy(), uptime: ProcessInfo.processInfo.systemUptime)
        policy.ready(version, uptime: ProcessInfo.processInfo.systemUptime, date: Date())
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        // Each assignment draws the window and the menu again.
        var next = policy
        next.setBusy(isBusy(), uptime: ProcessInfo.processInfo.systemUptime)
        let installs = next.shouldInstall(uptime: ProcessInfo.processInfo.systemUptime)
        if next != policy { policy = next }
        let title = next.menuTitle(date: Date())
        if title != menuTitle { menuTitle = title }
        if installs { installNow() }
    }

    private func failed() {
        install = nil
        timer?.invalidate()
        timer = nil
        menuTitle = nil
        policy.failed()
    }
    #else
    func start() {}
    func check() {}
    private func applyAutomatic() {}
    #endif
}

#if DISTRIBUTION
extension Updater: SPUUpdaterDelegate {
    /// Sparkle looks for no newer version from now on. It also installs this one whenever the app quits.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        ready(item.displayVersionString, immediateInstallationBlock)
        return true
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        AppStart.updateRestarts(windowIsOpen: isWindowOpen())
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        hasDownloadFailed = true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        defer { hasDownloadFailed = false }
        readAutomatic()
        guard let error = error as NSError?, error.code != Int(SUError.noUpdateError.rawValue) else { return }
        log("looking for updates failed: \(error)")
        // The user has seen the others in Sparkle's window.
        if updateCheck == .updatesInBackground, hasDownloadFailed || UpdatePolicy.isFailure(sparkleCode: error.code) { failed() }
    }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// No window over the picture. This happens after the user has put off an update in Sparkle's window. "Check for Updates…"
    /// shows it again, and quitting installs it.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate { log("version \(update.displayVersionString) waits for a click on Check for Updates…") }
    }
}
#endif
