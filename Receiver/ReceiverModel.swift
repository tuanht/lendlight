import AppKit
import CableCore

/// The state behind the menu and the window. It passes clicks on to `StreamReceiver`, and decides nothing about connections.
@MainActor
final class ReceiverModel: ObservableObject {
    @Published private(set) var overview = IMacOverview()
    @Published private(set) var opensAtLogin = false
    @Published private(set) var loginNeedsApproval = false
    @Published private(set) var keepsUnlocked = UserDefaults.standard.bool(forKey: ReceiverModel.unlockedKey)

    private static let unlockedKey = "keepsUnlocked"

    /// One for each approved Mac.
    var macs: [MacLink] { overview.macs }
    var notes: [IMacNote] { overview.notes }

    /// Starts a copy that takes over, when turning off "Open at login" ends this one. Nil otherwise.
    var handOver: ((@escaping @MainActor (Bool) -> Void) -> Void)?
    private var loginHandOver = LoginHandOver()

    private let receiver: StreamReceiver
    private let loginItem: LoginItem

    /// `approved` are the Macs that were approved before.
    init(_ receiver: StreamReceiver, approved: [Peer], loginItem: LoginItem) {
        self.receiver = receiver
        self.loginItem = loginItem
        overview.approved = approved
        refresh()
    }

    func start() {
        receiver.onChange = { [weak self] status in
            // Not a task for each, because they have to arrive in order.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(status) } }
        }
        receiver.keepUnlocked(keepsUnlocked)
        receiver.start()
    }

    /// While a Mac is connected, this iMac doesn't lock by itself.
    func keepUnlocked(_ on: Bool) {
        keepsUnlocked = on
        UserDefaults.standard.set(on, forKey: Self.unlockedKey)
        receiver.keepUnlocked(on)
    }

    /// The Mac knows, and the name is off the network, within about 0.3 seconds.
    func stop() {
        receiver.stop()
    }

    func perform(_ action: MacLink.Action, on id: String) {
        switch action {
        case .showDisplay: showDisplay(id)
        case .hideDisplay: hideDisplay(id)
        }
    }

    func showDisplay(_ id: String) {
        receiver.showDisplay(id)
    }

    func hideDisplay(_ id: String) {
        receiver.hideDisplay(id)
    }

    /// Only for a Mac that asked before. A no also ends control.
    func allowControl(_ id: String, _ isAllowed: Bool) {
        receiver.allowControl(id, isAllowed)
    }

    func allowAccessibility() {
        Permission.accessibility.request()
    }

    /// Disconnects from the Mac and removes its key.
    func forget(_ id: String) {
        receiver.forget(id)
    }

    func openAtLogin(_ on: Bool) {
        if !on, let handOver {
            if loginHandOver.turnOff() { handOver { [weak self] in self?.finishHandOver(hasNewCopy: $0) } }
        } else if !on || loginHandOver.turnOn() {
            loginItem.set(on)
        }
        refresh()
    }

    private func finishHandOver(hasNewCopy: Bool) {
        // macOS ends this copy anyway. If it didn't work, this one stays, and the new one ends after a while.
        if loginHandOver.finish(hasNewCopy: hasNewCopy), loginItem.set(false) {
            RunLoop.main.perform { NSApp.terminate(nil) }
        }
        refresh()
    }

    /// Reads what can change in System Settings without a word.
    func refresh() {
        // Each assignment draws the window again.
        let size = NSScreen.screens.first(where: \.isBuiltIn)?.frame.size
        let screenSize = size.map { DisplaySize(width: Int($0.width), height: Int($0.height)) }
        if overview.screenSize != screenSize { overview.screenSize = screenSize }
        let isOn = loginItem.isOn && !loginHandOver.isTurningOff
        if opensAtLogin != isOn { opensAtLogin = isOn }
        if loginNeedsApproval != loginItem.needsApproval { loginNeedsApproval = loginItem.needsApproval }
    }

    func update(_ status: StreamReceiver.Status) {
        var next = overview
        next.approved = status.approved
        next.connected = status.connected
        next.isLocalNetworkRefused = status.problem == .localNetworkRefused
        next.hasCable = status.hasCable
        next.needsAutomaticBrightness = status.needsAutomaticBrightness
        next.controlAnswers = status.controlAnswers
        next.isAccessibilityAllowed = status.isInputAllowed
        let hasNewApproval = next.hasNewApproval(since: overview)
        if next != overview { overview = next }
        if hasNewApproval {
            loginItem.turnOnOnce()
            refresh()
        }
    }
}
