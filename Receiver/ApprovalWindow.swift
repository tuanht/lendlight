import AppKit
import CableCore

/// Asks the iMac's user about a Mac. It looks like a macOS alert, but takes no focus when it appears, and
/// Return does nothing, so a key pressed while typing can't approve anybody.
@MainActor
final class ApprovalWindow: NSPanel {
    private static let textWidth: CGFloat = 260
    private static let unlocked = Notification.Name("com.apple.screenIsUnlocked")

    /// Nil after the answer.
    private var answered: ((Bool) -> Void)?
    private var observer: NSObjectProtocol?
    private var rule = AnswerRule(shownAt: .infinity)

    init(_ question: ApprovalQuestion, answered: @escaping (Bool) -> Void) {
        self.answered = answered
        super.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Only read by VoiceOver.
        title = question.title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        level = .approval
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = makeContent(question)
    }

    /// Without it, Escape would never arrive. A click makes it the key window.
    override var canBecomeKey: Bool { true }

    /// Every click and key for the window comes through here first.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .keyDown {
            // What this app itself posts is the input of a Mac.
            let isPlayed = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
            guard rule.counts(at: event.timestamp, isPlayed: isPlayed) else { return }
        }
        super.sendEvent(event)
    }

    /// Escape.
    override func cancelOperation(_ sender: Any?) {
        answer(false)
    }

    func show() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            }
        place()
        orderFrontRegardless()
        restartRule()
        watchWaking()
        PictureStage.shared.isAsking = true
        NSAccessibility.post(element: self, notification: .created)
    }

    /// Closes it without an answer.
    func withdraw() {
        answered = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        stopWatchingWaking()
        close()
        PictureStage.shared.isAsking = false
    }

    @objc private func restartRule() {
        rule = AnswerRule(shownAt: ProcessInfo.processInfo.systemUptime)
    }

    /// Nobody could see the question before that.
    private func watchWaking() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(restartRule), name: name, object: nil)
        }
        // Otherwise AppKit holds it back while another app is in front.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(restartRule), name: Self.unlocked,
                                                            object: nil, suspensionBehavior: .deliverImmediately)
    }

    private func stopWatchingWaking() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.removeObserver(self, name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.removeObserver(self, name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        DistributedNotificationCenter.default().removeObserver(self, name: Self.unlocked, object: nil)
    }

    private func answer(_ isAllowed: Bool) {
        guard let answered else { return }
        withdraw()
        answered(isAllowed)
    }

    @objc private func allow() { answer(true) }
    @objc private func decline() { answer(false) }

    private func place() {
        guard let screen = NSScreen.builtIn else { return }
        layoutIfNeeded()
        setFrameOrigin(NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.frame.midY - frame.height / 2))
    }

    private func makeContent(_ question: ApprovalQuestion) -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        // Neither has a key, and only Escape is handled above.
        let decline = NSButton(title: "Don't Allow", target: self, action: #selector(decline))
        let allow = NSButton(title: "Allow", target: self, action: #selector(allow))
        for button in [decline, allow] { button.controlSize = .large }
        let buttons = NSStackView(views: [decline, allow])
        buttons.distribution = .fillEqually
        buttons.spacing = 8

        let title = text(question.title, .boldSystemFont(ofSize: NSFont.systemFontSize))
        let detail = text(question.detail, .systemFont(ofSize: NSFont.smallSystemFontSize))
        let stack = NSStackView(views: [icon, title, detail, buttons])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(16, after: icon)
        stack.setCustomSpacing(18, after: detail)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        NSLayoutConstraint.activate([
            // The insets alone don't widen it.
            stack.widthAnchor.constraint(equalToConstant: Self.textWidth + 40),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            buttons.widthAnchor.constraint(equalToConstant: Self.textWidth),
        ])
        return stack
    }

    private func text(_ string: String, _ font: NSFont) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.font = font
        label.alignment = .center
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.textWidth
        label.widthAnchor.constraint(equalToConstant: Self.textWidth).isActive = true
        return label
    }
}
