import AppKit
import CableCore

/// Covers the whole built-in screen with the picture, or shows it small for tests on one Mac.
@MainActor
final class PictureWindow: NSWindow {
    /// Control-Option-Command-D was pressed. Heard only while this window has the keyboard.
    var onCloseKey: (() -> Void)?

    private let picture: PictureView
    private let isSmall: Bool
    private var observers: [NSObjectProtocol] = []

    init(picture: PictureView, isSmall: Bool) {
        self.picture = picture
        self.isSmall = isSmall
        super.init(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
                   styleMask: isSmall ? [.titled] : .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        contentView = picture
        backgroundColor = .black
        title = "Lendlight Display"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.control, .option, .command, .shift])
        guard modifiers == [.control, .option, .command],
              event.charactersIgnoringModifiers?.lowercased() == "d" else {
            return super.performKeyEquivalent(with: event)
        }
        onCloseKey?()
        return true
    }

    func show() {
        if isSmall {
            // macOS shows no new frames of a window that others cover.
            level = .floating
            collectionBehavior = .canJoinAllSpaces
        } else {
            // The options hide them while the app is active, and the level covers them otherwise.
            level = .mainMenu + 1
            collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        }
        observe(NSApplication.didChangeScreenParametersNotification, of: nil) {
            $0.place()
            $0.logScale()
        }
        observe(NSWindow.didChangeOcclusionStateNotification, of: self) {
            if $0.occlusionState.contains(.visible) { $0.picture.redraw() }
        }
        place()
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logScale()
    }

    override func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        NSApp.presentationOptions = []
        super.close()
    }

    private func observe(_ name: Notification.Name, of object: Any?, _ action: @escaping @MainActor (PictureWindow) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self.map(action) }
        })
    }

    /// AppKit would otherwise move the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        isSmall ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }) ?? .main else { return }
        if isSmall {
            setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40))
        } else {
            setFrame(screen.frame, display: true)
        }
    }

    /// `1:1` only when no step scales: the packet, the drawable, the window, and the screen itself.
    private func logScale() {
        let packet = CGSize(width: PictureView.pixelWidth, height: PictureView.pixelHeight)
        let window = picture.convertToBacking(picture.bounds).size
        // In a scaled setting, macOS draws in other pixels than the panel has.
        let drawn = screen.flatMap { CGDisplayCopyDisplayMode($0.displayID) }
            .map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) } ?? .zero
        let panel = screen.flatMap { Self.panelSize(of: $0.displayID) }
        let isExact = picture.drawableSize == packet && window == packet && panel == packet && drawn == packet
        func text(_ size: CGSize?) -> String { size.map { "\(Int($0.width)) x \(Int($0.height))" } ?? "unknown" }
        log("\(isExact ? "1:1" : "SCALED"): packet \(text(packet)), drawable \(text(picture.drawableSize)), "
            + "window \(text(window)), screen drawn at \(text(drawn)), its panel \(text(panel))")
    }

    private static func panelSize(of display: CGDirectDisplayID) -> CGSize? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return modes.first { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }
            .map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? kCGNullDirectDisplay
    }
}
