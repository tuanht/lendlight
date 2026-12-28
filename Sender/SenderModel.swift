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

    /// One for each approved or found iMac.
    var iMacs: [IMacLink] { overview.iMacs }
    var problems: Set<MacProblem> { overview.problems }

    private let run: SenderRun
    private let loginItem: LoginItem
    /// The first status only tells what was approved before.
    private var hasStatus = false

    init(_ run: SenderRun, loginItem: LoginItem) {
        self.run = run
        self.loginItem = loginItem
        refresh()
    }

    func start() {
        run.onChange = { [weak self] status in
            // Not a task for each, because they have to arrive in order.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(status) } }
        }
        run.start()
    }

    /// Calls `done` on any thread when the connection is closed and the virtual display is gone.
    func stop(done: @escaping () -> Void) {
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
    }

    func allowScreenRecording() {
        Permission.screenRecording.request()
        refresh()
    }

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
            loginItem.turnOnOnce()
            refresh()
        }
    }
}
