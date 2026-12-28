import AppKit
import CableCore

/// Shows the iMac's display settings instead of the picture, on behalf of the instructions on the Mac. The connection and the
/// picture go on meanwhile.
@MainActor
final class SettingsHelp {
    static let shared = SettingsHelp()

    private var panel: SettingsHelpPanel?

    private init() {}

    /// `name` as the Mac sent it. With `comesBack`, the picture returns by itself once the setting is off. `onBack` is called when the user clicked to see the picture again, and it is on its way.
    func show(for name: String, comesBack: Bool, onBack: @escaping () -> Void) {
        panel?.close()
        let panel = SettingsHelpPanel(name: name, comesBack: comesBack) { [weak self] in
            self?.end(showsPicture: true)
            onBack()
        }
        self.panel = panel
        PictureStage.shared.setAside {
            // Not before, because macOS is still moving to the desktop.
            SettingsPage.displays.open()
            panel.show()
        }
    }

    /// Does nothing when it isn't open. Without `showsPicture`, there is no picture any more.
    func end(showsPicture: Bool) {
        guard let panel else { return }
        self.panel = nil
        panel.close()
        PictureStage.shared.endAside(showsPicture: showsPicture)
    }
}

/// The way back to the picture, with the iMac's own mouse.
@MainActor
final class SettingsHelpPanel: NSPanel {
    private static let textWidth: CGFloat = 260
    private static let gap: CGFloat = 20, margin: CGFloat = 16

    private let back: () -> Void
    private var isClosed = false

    init(name: String, comesBack: Bool, back: @escaping () -> Void) {
        self.back = back
        super.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Only read by VoiceOver.
        title = "Lendlight Display"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = makeContent(PeerName.shown(name), comesBack: comesBack)
    }

    func show() {
        guard !isClosed, let screen = NSScreen.builtIn else { return }
        layoutIfNeeded()
        setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - frame.width - Self.gap, y: screen.visibleFrame.minY + Self.gap))
        orderFrontRegardless()
    }

    override func close() {
        isClosed = true
        super.close()
    }

    @objc private func goBack() { back() }

    private func makeContent(_ name: String, comesBack: Bool) -> NSView {
        let label = NSTextField(wrappingLabelWithString: "Turn off “Automatically adjust brightness”. "
            + (comesBack ? "The picture then comes back." : "Then click Back to \(name)."))
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.textWidth
        label.widthAnchor.constraint(equalToConstant: Self.textWidth).isActive = true
        let button = NSButton(title: "Back to \(name)", target: self, action: #selector(goBack))
        let stack = NSStackView(views: [label, button])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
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
}
