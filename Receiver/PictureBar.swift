import AppKit
import CableCore

/// The way out of the picture with the iMac's own mouse and keyboard: a bar in a window above the picture.
/// Make one when the picture appears, and close it with the picture.
@MainActor
final class PictureBar {
    private static let patience: TimeInterval = 3
    private static let gap: CGFloat = 12

    /// The bar shows, or no longer. The pointer goes with it.
    var onChange: ((Bool) -> Void)?

    private let panel: NSPanel
    private let isPictureInFront: () -> Bool
    private let disconnect: () -> Void
    private var movement = BarReveal()
    private var monitors: [Any] = []
    /// Hides the bar. Nil while it is hidden.
    private var timer: Timer?
    private var lastMovement: TimeInterval = 0

    /// `name` as the Mac sent it. The mouse shows the bar only where `isPictureInFront`.
    init(name: String, isPictureInFront: @escaping () -> Bool, disconnect: @escaping () -> Void) {
        self.isPictureInFront = isPictureInFront
        self.disconnect = disconnect
        panel = NSPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // The keyboard stays with the picture, which hears Escape.
        panel.becomesKeyOnlyIfNeeded = true
        // Only read by VoiceOver.
        panel.title = "Showing \(PeerName.shown(name))"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.level = .pictureBar
        // It appears in the visible space, which is the picture's then, and stays there.
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.acceptsMouseMovedEvents = true
        panel.contentView = makeContent()
        watchMouse()
    }

    /// Shows the bar and the pointer until 3 seconds after the last movement.
    func reveal() {
        lastMovement = ProcessInfo.processInfo.systemUptime
        guard timer == nil else { return }
        place()
        panel.orderFrontRegardless()
        onChange?(true)
        hide(after: Self.patience)
    }

    func hide() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        onChange?(false)
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        timer?.invalidate()
        timer = nil
        panel.close()
    }

    private func watchMouse() {
        // The first one sees the events of this app, the second one those of all others. Only keys would need a permission.
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated { self?.moved(event) }
                return event
            },
            NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated { self?.moved(event) }
            },
        ].compactMap { $0 }
    }

    private func moved(_ event: NSEvent) {
        let isReal = movement.moved(by: hypot(event.deltaX, event.deltaY), at: event.timestamp)
        // Once it shows, the smallest movement keeps it.
        if isReal || timer != nil, isPictureInFront() { reveal() }
    }

    private func hide(after time: TimeInterval) {
        let timer = Timer(timeInterval: time, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideIfUnused() }
        }
        // Also while a button is held down.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func hideIfUnused() {
        if panel.frame.contains(NSEvent.mouseLocation) { return hide(after: Self.patience) }
        let rest = lastMovement + Self.patience - ProcessInfo.processInfo.systemUptime
        if rest > 0 { return hide(after: rest) }
        hide()
    }

    private func place() {
        guard let screen = NSScreen.builtIn else { return }
        panel.layoutIfNeeded()
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - panel.frame.width / 2,
                                     y: screen.frame.maxY - panel.frame.height - Self.gap))
    }

    @objc private func leave() { disconnect() }

    private func makeContent() -> NSView {
        let label = NSTextField(labelWithString: panel.title)
        let button = NSButton(title: MacLink.Action.hideDisplay.title, target: self, action: #selector(leave))
        let stack = NSStackView(views: [label, button])
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 12)
        stack.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return stack
    }
}
