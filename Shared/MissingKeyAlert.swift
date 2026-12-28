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
        alert.informativeText = "macOS didn't let it read its key in your login keychain. With this key, \(here) proves to \(there) who "
            + "it is.\n\nOpen Keychain Access and unlock the login keychain, then open \(app) again. If macOS asks whether "
            + "\(app) may use the keychain, allow it."
        alert.addButton(withTitle: "Quit")
        // An app without a Dock icon doesn't come to the front by itself.
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
