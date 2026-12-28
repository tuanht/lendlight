import AppKit
import ServiceManagement

/// A page of System Settings.
enum SettingsPage {
    case network, localNetwork, screenRecording, accessibility, displays, loginItems

    func open() {
        guard let address else { return SMAppService.openSystemSettingsLoginItems() }
        if let url = URL(string: "x-apple.systempreferences:" + address) { NSWorkspace.shared.open(url) }
    }

    /// Nil where macOS has a call of its own.
    private var address: String? {
        switch self {
        case .network: "com.apple.Network-Settings.extension"
        case .localNetwork: "com.apple.preference.security?Privacy_LocalNetwork"
        case .screenRecording: "com.apple.preference.security?Privacy_ScreenCapture"
        // According to developers, it also opens System & App Protection Override on macOS 27.3. Apple doesn't document it.
        case .accessibility: "com.apple.preference.security?Privacy_Accessibility"
        case .displays: "com.apple.Displays-Settings.extension"
        case .loginItems: nil
        }
    }
}
