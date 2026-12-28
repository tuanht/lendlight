import ApplicationServices
import Foundation

/// What the user has to allow this app in System Settings.
enum Permission {
    case screenRecording, accessibility

    var isAllowed: Bool {
        switch self {
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        }
    }

    /// Whether the user has seen macOS's question. macOS shows it only once.
    var wasAsked: Bool { UserDefaults.standard.bool(forKey: askedKey) }

    /// From macOS 27.3 on, Accessibility is called System & App Protection Override, and macOS may show no question.
    static var hasProtectionOverride: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// Shows macOS's question the first time, and the page in System Settings after that.
    func request() {
        if !askOnce() || self == .accessibility && Self.hasProtectionOverride { page.open() }
    }

    /// Returns false, and does nothing, after the first time.
    @discardableResult
    func askOnce() -> Bool {
        guard !wasAsked else { return false }
        UserDefaults.standard.set(true, forKey: askedKey)
        switch self {
        case .screenRecording:
            CGRequestScreenCaptureAccess()
        case .accessibility:
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        return true
    }

    private var askedKey: String {
        switch self {
        case .screenRecording: "askedForScreenRecording"
        case .accessibility: "askedForAccessibility"
        }
    }

    private var page: SettingsPage {
        switch self {
        case .screenRecording: .screenRecording
        case .accessibility: .accessibility
        }
    }
}
