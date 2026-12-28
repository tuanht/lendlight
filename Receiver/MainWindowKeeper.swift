import AppKit

/// Keeps the app a regular one while the picture shows. `MainWindowController` takes the Dock icon away when its window
/// closes, and macOS then throws the picture's full-screen space away as well. So the main window only hides meanwhile,
/// and closes with the picture.
@MainActor
final class MainWindowKeeper: NSObject, NSWindowDelegate {
    private let controller: MainWindowController
    private var isPutAway = false

    init(_ controller: MainWindowController) {
        self.controller = controller
        super.init()
        controller.window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard PictureStage.shared.isInUse else { return true }
        isPutAway = true
        sender.orderOut(nil)
        return false
    }

    func pictureEnded() {
        // It may have been opened again.
        if isPutAway, !controller.window.isVisible { controller.window.close() }
        isPutAway = false
        if !controller.isOpen { NSApp.setActivationPolicy(.accessory) }
    }

    // Everything else goes to the controller.
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || controller.responds(to: selector)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { controller }
}
