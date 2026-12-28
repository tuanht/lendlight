import AppKit
import CableCore

/// Says that this Mac controls the iMac, for as long as it does. It has no buttons, because the pointer is hidden then.
@MainActor
final class ControlPanel: NSPanel {
    private static let gap: CGFloat = 8, margin: CGFloat = 14, textWidth: CGFloat = 330

    /// Control-Option-Command-K, while the panel has the keyboard.
    var onShortcut: (() -> Void)?

    /// Typing doesn't reach the iMac.
    var isTypingBlocked = false {
        didSet {
            guard isTypingBlocked != oldValue else { return }
            rebuild()
            if isTypingBlocked { announce(ControlPanelText.typingBlocked) }
        }
    }

    /// This Mac has no other screen.
    var connectsDisplay: Bool {
        didSet { if connectsDisplay != oldValue { rebuild() } }
    }

    private let name: String
    private var text: ControlPanelText { ControlPanelText(name: name, connectsDisplay: connectsDisplay) }
    private var area = NSRect.zero

    /// `name` as the iMac sent it.
    init(name: String, connectsDisplay: Bool) {
        self.name = name
        self.connectsDisplay = connectsDisplay
        super.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Only read by VoiceOver.
        title = text.title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = makeContent()
    }

    /// Takes no focus.
    func show(on screen: NSScreen) {
        move(to: screen)
        orderFrontRegardless()
        announce("\(text.title). \(text.shortcut)")
    }

    /// The screens have changed.
    func move(to screen: NSScreen) {
        area = screen.visibleFrame
        place()
    }

    // MARK: The keyboard

    override var canBecomeKey: Bool { true }

    /// What the user types is meant for the iMac. So it does nothing here, and Command-Q doesn't quit Lendlight.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat, let flags = event.cgEvent?.flags, CapturedEvent.isShortcut(event.keyCode, flags) else { return }
        onShortcut?()
    }

    // MARK: Content

    private func rebuild() {
        contentView = makeContent()
        place()
    }

    private func place() {
        layoutIfNeeded()
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.maxY - frame.height - Self.gap))
    }

    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func makeContent() -> NSView {
        let title = label(text.title, .boldSystemFont(ofSize: NSFont.systemFontSize))
        let shortcut = label(text.shortcut, .systemFont(ofSize: NSFont.systemFontSize))
        let stack = NSStackView(views: [title] + (isTypingBlocked ? [makeProblem()] : []) + [shortcut])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Self.margin),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.margin),
            content.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: Self.margin),
            content.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: Self.margin),
        ])
        return content
    }

    private func makeProblem() -> NSView {
        let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.preferringMulticolor()) ?? NSImage()
        let icon = NSImageView(image: symbol)
        icon.setAccessibilityElement(false)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let problem = NSStackView(views: [icon, label(ControlPanelText.typingBlocked, .systemFont(ofSize: NSFont.systemFontSize))])
        problem.alignment = .firstBaseline
        problem.spacing = 6
        return problem
    }

    private func label(_ string: String, _ font: NSFont) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.font = font
        label.isSelectable = false
        // A label that wraps has no width of its own.
        label.preferredMaxLayoutWidth = Self.textWidth
        let width = min(Self.textWidth, label.cell?.cellSize.width.rounded(.up) ?? Self.textWidth)
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }
}
