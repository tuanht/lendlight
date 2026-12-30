import AppKit
import CableCore
import SwiftUI

/// The one window of the app. The Dock icon and the app's menu bar show only while it is open.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let width: CGFloat = 460

    let window: NSWindow
    var onClose: (() -> Void)?

    private let content: AnyView
    /// Only while the window is open, so that a closed one does no work.
    private var hosting: NSHostingController<FittingContent>?

    init(title: String, content: some View) {
        self.content = AnyView(content)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        super.init()
        window.title = isDebugBuild ? "\(title) (DEBUG)" : title
        // Apple advises against the app's name as a visible title. Mission Control, the Window menu and VoiceOver still use it.
        // A debug build shows it, so that nobody takes it for the release.
        window.titleVisibility = isDebugBuild ? .visible : .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("main")
    }

    /// Also while it is minimized.
    var isOpen: Bool { hosting != nil }

    /// Also brings an open window to the front.
    func show() {
        if hosting == nil {
            let hosting = NSHostingController(rootView: fittingContent)
            hosting.sizingOptions = .preferredContentSize
            self.hosting = hosting
            // The window takes the height of the content then.
            let place = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            window.contentViewController = hosting
            window.setFrameTopLeftPoint(place)
        }
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Without it, macOS can leave the window behind the others when the menu bar icon opens it.
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window.contentViewController = nil
        hosting = nil
        NSApp.setActivationPolicy(.accessory)
        onClose?()
    }

    /// Moves it to another screen if it is on this one, with its sheet.
    func leave(_ display: CGDirectDisplayID) {
        let number = NSDeviceDescriptionKey("NSScreenNumber")
        guard window.isVisible, window.screen?.deviceDescription[number] as? CGDirectDisplayID == display,
              let other = NSScreen.screens.first(where: { $0.deviceDescription[number] as? CGDirectDisplayID != display })
        else { return }
        window.setFrameOrigin(NSPoint(x: other.visibleFrame.midX - window.frame.width / 2,
                                      y: other.visibleFrame.midY - window.frame.height / 2))
    }

    func windowDidChangeScreen(_ notification: Notification) {
        hosting?.rootView = fittingContent
    }

    /// When the content grows, the bottom can end up below the screen.
    func windowDidResize(_ notification: Notification) {
        // AppKit sets the place only after this.
        DispatchQueue.main.async { [window] in
            guard window.isVisible, let screen = window.screen?.visibleFrame, window.frame.minY < screen.minY else { return }
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: screen.minY))
        }
    }

    /// An open question would otherwise keep the app from quitting.
    func windowWillBeginSheet(_ notification: Notification) {
        DispatchQueue.main.async { [window] in window.attachedSheet?.preventsApplicationTerminationWhenModal = false }
    }

    private var fittingContent: FittingContent {
        let screen = (window.screen ?? .main)?.visibleFrame.height ?? .infinity
        return FittingContent(content: content, width: Self.width,
                              maxHeight: screen - window.frameRect(forContentRect: .zero).height)
    }
}

/// As tall as the content, up to `maxHeight`. The form scrolls then.
private struct FittingContent: View {
    let content: AnyView
    let width, maxHeight: CGFloat

    var body: some View {
        FittingLayout(width: width, maxHeight: maxHeight) { content }
    }
}

private struct FittingLayout: Layout {
    let width, maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
        return CGSize(width: width, height: WindowHeight.fitting(ideal, atMost: maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
