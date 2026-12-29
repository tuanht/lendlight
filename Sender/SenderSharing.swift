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
    var edge: (UserDefaults) -> InputCapture.Edge = { VirtualDisplay.sharedPlace(in: $0) }
    var isLidClosed: @MainActor () -> Bool = { BrightnessSource.isLidClosed ?? false }
    /// Where the panel can be seen.
    var screenForPanel: @MainActor () -> NSScreen? = { VirtualDisplay.screenForPanel }
    /// Calls the action at each Control-Option-Command-K, until the object is gone. Nil if macOS refuses.
    var makeShortcut: @MainActor (@escaping () -> Void) -> AnyObject? = { GlobalShortcut(onPress: $0) }
    var hasFocus: @MainActor (ControlPanel) -> Bool = { $0.isKeyWindow }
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

    /// `isOn`, `situation` or `isControlling` has changed.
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
    private var ability = SharingSituation.Start.unknown
    private var isEdgeRefused = false
    /// As the iMac sent it.
    private var name = ""
    private var edge: InputCapture.Edge?
    private var shortcut: AnyObject?
    /// macOS doesn't change its mind soon, so ask again only after sharing or the iMac's answer changed.
    private var isShortcutRefused = false
    /// What `onChange` told last.
    private var told: (isOn: Bool, situation: SharingSituation, isControlling: Bool)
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
        told = (isOn, .off, false)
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
            control.screenChanged(isOff: isOff, at: Self.now)
        }
        update()
    }

    private func handle(_ event: InputCapture.Event) {
        switch event {
        case .ready(let isReady):
            ability = isReady ? .possible : .unknown
        case .failed:
            ability = .failed
        case .edge(let isWatched):
            isEdgeRefused = !isWatched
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
            // The pointer didn't cross the edge, so the iMac's stays where it is.
            capture.begin(edge: (edge ?? system.edge(settings)).edge, position: nil, endsAtEdge: !control.isAlone)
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
                MainActor.assumeIsolated {
                    self?.placePanel()
                    self?.update()
                }
            }
    }

    private func update() {
        guard !isStopped else { return }
        let isAllowed = isOn && system.capture.isAllowed()
        let isReady = ability == .possible && isAllowed
        let wasAlone = control.isAlone, hasOtherScreen = isOn && system.hasOtherScreen()
        control.became(isReady: isReady)
        let command = isOn ? control.look(hasOtherScreen: hasOtherScreen, isLidClosed: system.isLidClosed(), at: Self.now) : nil
        updateEdge(isAllowed: isAllowed, hasOtherScreen: hasOtherScreen)
        if control.isAlone != wasAlone {
            capture.endAtEdge(!control.isAlone)
            panel?.connectsDisplay = control.isAlone
        }
        updateShortcut()
        perform(command)
        situation = SharingSituation(isOn: isOn, isAllowed: isAllowed, isOutdated: isOutdated, answer: answer, start: ability,
                                     edge: edge?.edge ?? .right, hasEdge: !isEdgeRefused, hasShortcut: !isShortcutRefused)
        let now = (isOn, situation, isControlling)
        guard now != told else { return }
        told = now
        onChange?()
    }

    /// Again after the permission came, because `InputCapture` doesn't look for that.
    private func updateEdge(isAllowed: Bool, hasOtherScreen: Bool) {
        // A screen that is gone for a moment has no place to read. Once it is gone for good, the pointer must not come back
        // to a desktop that nobody sees.
        if isAllowed, !hasOtherScreen, !control.isAlone { return }
        let edge = isAllowed && hasOtherScreen ? system.edge(settings) : nil
        guard edge != self.edge else { return }
        self.edge = edge
        capture.watch(edge)
    }

    /// Only while it does something, so that other apps can use it otherwise.
    private func updateShortcut() {
        // Alone, it brings the display back, whatever the iMac answers.
        let isDisplayOff = answer != nil || isOutdated
        guard isOn, ability == .possible || isControlling || control.isAlone && isDisplayOff else {
            shortcut = nil
            isShortcutRefused = false
            return
        }
        guard shortcut == nil, !isShortcutRefused else { return }
        shortcut = system.makeShortcut { [weak self] in self?.shortcutPressed() }
        isShortcutRefused = shortcut == nil
    }

    private func shortcutPressed() {
        perform(control.shortcutPressed(at: Self.now))
    }

    // MARK: The panel

    private func showPanel() {
        closePanel()
        let panel = ControlPanel(name: name, connectsDisplay: control.isAlone)
        panel.onShortcut = { [weak self] in self?.shortcutPressed() }
        self.panel = panel
        if let screen = system.screenForPanel() ?? .main { panel.show(on: screen) }
        secureInput = SecureInputCheck()
        checkSecureInput()
        let timer = Timer(timeInterval: Self.secureInputEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSecureInput() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        secureInputTimer = timer
    }

    private func placePanel() {
        if let panel, let screen = system.screenForPanel() { panel.move(to: screen) }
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
        switch secureInput.look(isOn: system.isSecureInputOn(), hasFocus: system.hasFocus(panel)) {
        case .takeFocus:
            log("a password field holds the keyboard, so Lendlight takes the focus")
            appBefore = system.takeFocus(panel) ?? appBefore
        case .showProblem: panel.isTypingBlocked = true
        case .hideProblem: panel.isTypingBlocked = false
        case nil: break
        }
    }
}
