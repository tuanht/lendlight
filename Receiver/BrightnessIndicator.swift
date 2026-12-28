import AppKit
import CableCore

/// Shows the brightness for a moment after a key press: above the picture as one of its layers, and otherwise in a small
/// window that lets clicks through.
@MainActor
final class BrightnessIndicator {
    static let shared = BrightnessIndicator()

    private static let time: TimeInterval = 1, fadingTime: TimeInterval = 0.25
    private static let gap: CGFloat = 140

    private let view = BrightnessIndicatorView()
    private var panel: NSPanel?
    private var timer: Timer?
    /// Only the end of the newest fading counts.
    private var fading = 0

    private init() {}

    /// Again for each key press. The one that shows then changes.
    func show(_ level: Double) {
        fading += 1
        timer?.invalidate()
        view.level = level
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0
            view.animator().alphaValue = 1
        }
        if let picture = PictureStage.shared.visiblePicture { put(in: picture) } else { showPanel() }
        let timer = Timer(timeInterval: Self.time, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.fade() } }
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func put(in picture: NSView) {
        if view.superview !== picture {
            picture.addSubview(view)
            closePanel()
        }
        view.setFrameOrigin(NSPoint(x: picture.bounds.midX - view.frame.width / 2, y: Self.gap))
    }

    private func showPanel() {
        guard let screen = NSScreen.builtIn else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        if view.superview !== panel.contentView {
            view.setFrameOrigin(.zero)
            panel.contentView?.addSubview(view)
        }
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - view.frame.width / 2, y: screen.frame.minY + Self.gap))
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.level = .approval
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    private func fade() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return remove() }
        let fading = fading
        NSAnimationContext.runAnimationGroup {
            $0.duration = Self.fadingTime
            view.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, fading == self.fading else { return }
                self.remove()
            }
        }
    }

    private func remove() {
        view.removeFromSuperview()
        closePanel()
    }

    private func closePanel() {
        panel?.close()
        panel = nil
    }
}

/// The same in light and dark mode.
final class BrightnessIndicatorView: NSView {
    private static let size = NSSize(width: 280, height: 48)
    private static let symbol = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 18, weight: .regular).applying(.init(paletteColors: [.white])))

    var level = 0.0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue(level.formatted(.percent.precision(.fractionLength(0))))
        }
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel("Brightness")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks are for the picture.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        if let symbol = Self.symbol {
            symbol.draw(in: NSRect(x: 30 - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
        }
        for (index, fill) in IndicatorSegments.fill(level).enumerated() {
            let segment = NSRect(x: 54 + CGFloat(index) * 13, y: bounds.midY - 7, width: 11, height: 14)
            NSColor.white.withAlphaComponent(0.25).setFill()
            segment.fill()
            NSColor.white.setFill()
            NSRect(x: segment.minX, y: segment.minY, width: segment.width * fill, height: segment.height).fill()
        }
    }
}
