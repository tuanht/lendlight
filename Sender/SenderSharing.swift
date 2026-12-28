import AppKit
import Carbon.HIToolbox
import CableCore

/// The calls to macOS that `SenderSharing` needs, so that a test can stand in for them.
struct SharingSystem {
    var capture = CaptureSystem.real
    /// Whether macOS hides all keys from taps now, because a password is typed.
    var isSecureInputOn: () -> Bool = { IsSecureEventInputEnabled() }
    var hasOtherScreen: () -> Bool = { VirtualDisplay.hasOtherScreen }
    /// Where the pointer goes over to the iMac.
    var edge: () -> InputCapture.Edge = { VirtualDisplay.sharedPlace }
    /// Calls the action at each Control-Option-Command-K, until the object is gone. Nil if macOS refuses.
    var makeShortcut: @MainActor (@escaping () -> Void) -> AnyObject? = { GlobalShortcut(onPress: $0) }
    /// Moves the keyboard to the panel, and out of the field that has it. Returns the app that was in front.
    var takeFocus: @MainActor (ControlPanel) -> NSRunningApplication? = { panel in
        let before = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        return before == .current ? nil : before
    }
}

/// Shares this Mac's keyboard and trackpad with the iMac while the display is off. `InputCapture` does the catching, and
/// `SharingControl` decides when. This has the switch, the shortcut and the panel.
@MainActor
final class SenderSharing {
    private static let key = "sharesInput"
    private static let secureInputEvery: TimeInterval = 0.5

    /// What the user chose, or the default.
    static func isOn(in settings: UserDefaults) -> Bool {
        settings.object(forKey: key) as? Bool ?? InputDefaults.share
    }

    /// Something that the window or the menu shows has changed.
    var onChange: (() -> Void)?
    /// Control began, or it ended.
    var onControl: ((Bool) -> Void)?
    var onConnectDisplay: (() -> Void)?

    private(set) var isOn: Bool
    private(set) var situation = SharingSituation.off
    var isControlling: Bool { control.isControlling }

    private let settings: UserDefaults
    private let system: SharingSystem
    private nonisolated let capture: InputCapture
    private var control = SharingControl()
    private var answer: InputReadiness?
    private var isOutdated = false
    private var isReady = false
    /// As the iMac sent it.
    private var name = ""
    private var edge: InputCapture.Edge?
    private var shortcut: AnyObject?
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var isStopped = false

    // While controlling.
    private var panel: ControlPanel?
    private var secureInput = SecureInputCheck()
    private var secureInputTimer: Timer?
    private var appBefore: NSRunningApplication?

    init(settings: UserDefaults, system: SharingSystem) {
        self.settings = settings
        self.system = system
        isOn = Self.isOn(in: settings)
        capture = InputCapture(system: system.capture)
        capture.onEvent = { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(event) } }
        }
    }

    /// Call it before the first event of `SenderRun`.
    func start() {
        watchThisMac()
        update()
    }

    /// The app quits. This Mac has its keyboard, trackpad and pointer back when it returns.
    func stop() {
        isStopped = true
        capture.end()
        capture.close()
        timer?.invalidate()
        timer = nil
        shortcut = nil
        closePanel()
    }

    /// The caller tells `SenderRun` too.
    func share(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        settings.set(isOn, forKey: Self.key)
        if !isOn { capture.end() }
        watchThisMac()
        update()
    }

    /// The menu. Does nothing while already controlling.
    func startControl() {
        perform(control.start(at: Self.now))
    }

    /// Everything from `SenderRun.onInput`, on its queue. Control must not wait for the main thread to end.
    nonisolated func handle(_ link: SenderRun.InputLink) {
        capture.handle(link)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.follow(link) } }
    }

    // MARK: Events

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func follow(_ link: SenderRun.InputLink) {
        switch link {
        case .answer(let answer, let channel):
            self.answer = answer
            isOutdated = false
            name = channel.iMac.name
        case .outdated:
            answer = nil
            isOutdated = true
        case .ended:
            answer = nil
            isOutdated = false
        case .screenOff(let isOff):
            control.isScreenOff = isOff
        }
        update()
    }

    private func handle(_ event: InputCapture.Event) {
        switch event {
        case .ready(let isReady):
            self.isReady = isReady
        case .began:
            control.began(at: Self.now)
            // It was on its way when the user switched sharing off.
            if !isOn { capture.end() }
            showPanel()
            onControl?(true)
        case .ended(let reason):
            let command = control.ended(reason, at: Self.now)
            closePanel()
            onControl?(false)
            perform(command)
        }
        update()
    }

    private func perform(_ command: SharingControl.Command?) {
        switch command {
        case .begin:
            // In the middle of the edge, because the pointer didn't cross it.
            capture.begin(edge: (edge ?? system.edge()).edge, position: 0.5, endsAtEdge: control.hasOtherScreen)
        case .end: capture.end()
        case .connectDisplay: onConnectDisplay?()
        case nil: break
        }
    }

    // MARK: This Mac

    /// Screens and the permission change without a word. Looks only while sharing is on.
    private func watchThisMac() {
        guard isOn != (timer != nil) else { return }
        guard isOn else {
            timer?.invalidate()
            timer = nil
            screenObserver.map(NotificationCenter.default.removeObserver)
            screenObserver = nil
            return
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
    }

    private func update() {
        guard !isStopped else { return }
        let isAllowed = isOn && system.capture.isAllowed()
        let hadOtherScreen = control.hasOtherScreen
        if isOn { control.hasOtherScreen = system.hasOtherScreen() }
        control.became(isReady: isReady && isAllowed)
        // Again after the permission came, because `InputCapture` doesn't look for that. Without another screen, the pointer
        // must not come back to a desktop that nobody sees.
        let edge = isAllowed && control.hasOtherScreen ? system.edge() : nil
        if edge != self.edge {
            self.edge = edge
            capture.watch(edge)
        }
        if control.hasOtherScreen != hadOtherScreen {
            capture.endAtEdge(control.hasOtherScreen)
            if panel != nil { showPanel() }
        }
        // Only while it does something, so that other apps can use it otherwise.
        let needsShortcut = isOn && (isReady || isControlling)
        if needsShortcut, shortcut == nil {
            shortcut = system.makeShortcut { [weak self] in self?.shortcutPressed() }
        } else if !needsShortcut {
            shortcut = nil
        }
        perform(control.look())
        situation = SharingSituation(isOn: isOn, isAllowed: isAllowed, isOutdated: isOutdated, answer: answer, mayBegin: isReady,
                                     edge: edge?.edge ?? .right)
        onChange?()
    }

    private func shortcutPressed() {
        perform(control.shortcutPressed(at: Self.now))
    }

    // MARK: The panel

    /// Also when its text has to change.
    private func showPanel() {
        closePanel()
        let panel = ControlPanel(name: name, connectsDisplay: !control.hasOtherScreen)
        panel.onShortcut = { [weak self] in self?.shortcutPressed() }
        self.panel = panel
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? .main { panel.show(on: screen) }
        secureInput = SecureInputCheck()
        checkSecureInput()
        let timer = Timer(timeInterval: Self.secureInputEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSecureInput() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        secureInputTimer = timer
    }

    private func closePanel() {
        secureInputTimer?.invalidate()
        secureInputTimer = nil
        panel?.close()
        panel = nil
        // The user goes on where they were.
        if let appBefore, NSApp.isActive {
            NSApp.yieldActivation(to: appBefore)
            appBefore.activate()
        }
        appBefore = nil
    }

    private func checkSecureInput() {
        guard let panel else { return }
        switch secureInput.look(isOn: system.isSecureInputOn()) {
        case .takeFocus:
            log("a password field holds the keyboard, so Lendlight takes the focus")
            appBefore = system.takeFocus(panel) ?? appBefore
        case .showProblem: panel.isTypingBlocked = true
        case .hideProblem: panel.isTypingBlocked = false
        case nil: break
        }
    }
}
