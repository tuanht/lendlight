import Foundation

/// Why the app started. The window opens if the user opened the app. After a login or a crash, only the icon in the menu bar
/// shows. A copy that takes over, also after an update, leaves the window as it was.
public struct AppStart: Equatable, Sendable {
    public let opensWindow: Bool

    private static let windowKey = "windowBeforeUpdate", dateKey = "updateRestartedAt"
    /// An update takes seconds. A later start is not its own.
    private static let longest: TimeInterval = 120

    /// `isAtLogin` means that macOS opened the app and not the user. `windowBeforeHandOver` is nil without another copy before.
    public init(isAtLogin: Bool, windowBeforeHandOver: Bool? = nil, settings: UserDefaults = .standard, date: Date = Date()) {
        let restarted = settings.object(forKey: Self.dateKey) as? Date
        let windowBeforeUpdate = settings.bool(forKey: Self.windowKey)
        settings.removeObject(forKey: Self.dateKey)
        settings.removeObject(forKey: Self.windowKey)
        if isAtLogin {
            opensWindow = false
        } else if let windowBeforeHandOver {
            opensWindow = windowBeforeHandOver
        } else if let restarted, (0 ... Self.longest).contains(date.timeIntervalSince(restarted)) {
            opensWindow = windowBeforeUpdate
        } else {
            opensWindow = true
        }
    }

    /// Call it right before the update ends the app and opens it again.
    public static func updateRestarts(windowIsOpen: Bool, settings: UserDefaults = .standard, date: Date = Date()) {
        settings.set(date, forKey: dateKey)
        settings.set(windowIsOpen, forKey: windowKey)
    }
}
