import AppKit
import Carbon.HIToolbox
import CableCore

/// Shows the picture in full screen, or small for tests on one Mac. `PictureStage` opens a new one each time.
@MainActor
final class PictureWindow: NSWindow, NSWindowDelegate {
    private static let startSize = NSSize(width: 960, height: 540)

    /// The bar's button was clicked, or Control-Option-Command-D or a key or menu item for leaving full screen used.
    /// Keys are heard only while this window has the keyboard.
    var onLeave: (() -> Void)?
    /// What macOS reports about full screen.
    var onTransition: ((FullScreenOrder.Event) -> Void)?
    var isAsking = false { didSet { updatePointer() } }

    private enum Place { case small, fullScreen, overDesktop }

    private var picture: PictureView?
    private var size = PictureView.panel
    private var macName = ""
    private var place = Place.small
    private var isOpen = false
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// Only while the picture covers the screen.
    private var bar: PictureBar?
    private var pointer = PicturePointer()

    init() {
        // With a title bar, macOS would lay it over the top of the picture in full screen.
        super.init(contentRect: NSRect(origin: .zero, size: Self.startSize), styleMask: [.borderless, .resizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // macOS would otherwise open its full screen again at the next start.
        isRestorable = false
        backgroundColor = .black
        title = "Lendlight Display"
        delegate = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.control, .option, .command, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        guard modifiers == [.control, .option, .command] && key == "d" || modifiers == [.control, .command] && key == "f" else {
            return super.performKeyEquivalent(with: event)
        }
        onLeave?()
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == kVK_Escape, let bar else { return super.keyDown(with: event) }
        bar.reveal()
    }

    /// From the menu. AppKit would put a small window on the desktop first.
    override func toggleFullScreen(_ sender: Any?) {
        onLeave?()
    }

    // MARK: Picture

    /// Again also when only the size changed.
    func show(_ picture: PictureView, _ size: PixelSize, of macName: String) {
        let isSame = picture === self.picture
        self.picture = picture
        self.size = size
        self.macName = macName
        if isSame { return logScale() }
        contentView = picture
        if bar != nil { startBar() }
        updatePointer()
    }

    func removePicture() {
        picture = nil
        contentView = NSView()
    }

    // MARK: Place

    func showSmall() {
        styleMask = [.titled]
        // macOS shows no new frames of a window that others cover.
        level = .floating
        collectionBehavior = .canJoinAllSpaces
        open(at: .small)
        logScale()
    }

    func enterFullScreen() {
        collectionBehavior = .fullScreenPrimary
        open(at: .fullScreen)
        super.toggleFullScreen(nil)
    }

    /// When full screen fails. The options hide the menu bar and the Dock while the app is active, and the level covers
    /// them otherwise.
    func coverDesktop() {
        level = .picture
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        open(at: .overDesktop)
        startBar()
        logScale()
    }

    private func open(at place: Place) {
        self.place = place
        isOpen = true
        observe(NSApplication.didChangeScreenParametersNotification) {
            $0.setPlace()
            $0.logScale()
        }
        observe(NSWindow.didChangeOcclusionStateNotification, of: self) {
            if $0.occlusionState.contains(.visible) { $0.picture?.redraw() }
        }
        if place != .small {
            // AppKit sends no movements otherwise, also not to the bar's monitors.
            acceptsMouseMovedEvents = true
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                observe(name) { $0.updatePointer() }
            }
            observe(NSWindow.didBecomeKeyNotification, of: self) { $0.updatePointer() }
            observe(NSWorkspace.activeSpaceDidChangeNotification, in: NSWorkspace.shared.notificationCenter) {
                // Over the desktop, the picture is in every space, but the bar isn't.
                if !$0.isOnActiveSpace || $0.place == .overDesktop { $0.bar?.hide() }
                $0.updatePointer()
            }
        }
        setPlace()
        comeToFront()
        updatePointer()
    }

    /// Also from another space.
    func comeToFront() {
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// In full screen, its space goes away with it, without a detour over a small window. macOS doesn't go there first
    /// when the user is in another space.
    override func close() {
        cleanUp()
        super.close()
    }

    private func cleanUp() {
        guard isOpen else { return }
        isOpen = false
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        bar?.close()
        bar = nil
        // It would stay invisible until the next movement.
        NSCursor.arrow.set()
        if place == .overDesktop { NSApp.presentationOptions = [] }
    }

    private func observe(_ name: Notification.Name, of object: Any? = nil, in center: NotificationCenter = .default,
                         _ action: @escaping @MainActor (PictureWindow) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self.map(action) }
        }))
    }

    /// AppKit would otherwise move the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        place == .small ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }

    private func setPlace() {
        // In full screen, macOS sets the size.
        guard let screen = NSScreen.builtIn, !styleMask.contains(.fullScreen) else { return }
        switch place {
        case .small:
            setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40))
        case .fullScreen:
            // From here, it grows to the whole screen.
            setFrameOrigin(NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.frame.midY - frame.height / 2))
        case .overDesktop:
            setFrame(screen.frame, display: true)
        }
    }

    // MARK: Bar and pointer

    private func startBar() {
        bar?.close()
        pointer.showsBar = false
        let bar = PictureBar(name: macName) { [weak self] in
            self.map { $0.isVisible && $0.isOnActiveSpace && NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false
        } disconnect: { [weak self] in
            self?.onLeave?()
        }
        bar.onChange = { [weak self] in
            self?.pointer.showsBar = $0
            self?.updatePointer()
        }
        self.bar = bar
    }

    private func updatePointer() {
        guard place != .small, isVisible else { return }
        pointer.isInFront = isOnActiveSpace
        pointer.isActive = NSApp.isActive
        pointer.isAsking = isAsking
        picture?.showsPointer = !pointer.isHidden
    }

    // MARK: Full screen

    /// AppKit's own choice lets the menu bar and the Dock slide in at the edges, and the menu bar would cover the bar.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions)
        -> NSApplication.PresentationOptions {
        [.fullScreen, .hideDock, .hideMenuBar]
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        // So late that `PictureStage` gave up. Its space would stay, and be empty.
        guard isOpen else { return super.close() }
        startBar()
        // The app may have become active only during the transition.
        if isOnActiveSpace, !isKeyWindow { comeToFront() }
        updatePointer()
        logScale()
        onTransition?(.entered)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        log("macOS could not enter full screen")
        onTransition?(.failed)
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        onTransition?(.leaving)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        // macOS can also end full screen without `close`, for example from Mission Control.
        cleanUp()
        orderOut(nil)
        onTransition?(.left)
    }

    // MARK: Size

    /// `1:1` only when no step scales: the packet, the drawable, the window, and the screen itself.
    private func logScale() {
        guard let picture else { return }
        let packet = CGSize(width: size.width, height: size.height)
        let window = picture.convertToBacking(picture.bounds).size
        // In a scaled setting, macOS draws in other pixels than the panel has.
        let drawn = screen.flatMap { CGDisplayCopyDisplayMode($0.displayID) }
            .map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) } ?? .zero
        let panel = screen.flatMap { Panel.mode(of: $0.displayID) }
            .map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
        let isExact = picture.drawableSize == packet && window == packet && panel == packet && drawn == packet
        func text(_ size: CGSize?) -> String { size.map { "\(Int($0.width)) x \(Int($0.height))" } ?? "unknown" }
        log("\(isExact ? "1:1" : "SCALED"): packet \(text(packet)), drawable \(text(picture.drawableSize)), "
            + "window \(text(window)), screen drawn at \(text(drawn)), its panel \(text(panel))")
    }
}

extension NSWindow.Level {
    static let picture = mainMenu + 1
    static let pictureBar = picture + 1
    static let approval = pictureBar + 1
}

extension NSScreen {
    /// The iMac's own screen, or another one when that is missing.
    static var builtIn: NSScreen? {
        screens.first(where: \.isBuiltIn) ?? .main
    }

    var isBuiltIn: Bool { CGDisplayIsBuiltin(displayID) != 0 }

    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? kCGNullDirectDisplay
    }
}
