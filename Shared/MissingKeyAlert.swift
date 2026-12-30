import AppKit

/// Without its key, the app can't start. It has no menu yet, so nothing else would tell why it doesn't open.
@MainActor
enum MissingKeyAlert {
    /// `app` as it is called on this computer, which is `here` to the user, and proves its key to the one that is `there`.
    /// Returns once the user has clicked.
    static func show(app: String, here: String, there: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "\(app) can't open"
        alert.informativeText = "It couldn't read its key. With this key, \(here) proves to \(there) who it is.\n\nOpen \(app) again. If macOS "
            + "asks whether \(app) may use the keychain, allow it: the key moves from there into a file, once. If macOS doesn't "
            + "ask, check that you can open the folder \(Bundle.main.bundleIdentifier ?? "") in Library/Application Support."
        alert.addButton(withTitle: "Quit")
        // An app without a Dock icon doesn't come to the front by itself.
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
