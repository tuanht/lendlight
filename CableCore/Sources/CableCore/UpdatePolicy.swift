import Foundation

/// When a downloaded update may replace the app, and what the window and the menu say about it.
/// Times are the seconds that the computer has been up, and `date` is the wall clock.
public struct UpdatePolicy: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        /// The new version, downloaded and ready.
        case waiting(String)
        case failed
        /// Replacing the app would need an administrator's password, or macOS runs it from a hidden copy.
        case cannotReplace
    }

    /// How long nothing may be going on before an update installs.
    public static let quietTime = 60.0
    /// How long an update waits before the menu offers it.
    public static let menuTime = 7 * 86_400.0

    public private(set) var state: State
    /// Nil while the app is busy, and until it says for the first time that it isn't.
    private var quietSince: Double?
    private var hasInstalled = false
    private var waitingSince: Date?

    public init(canReplace: Bool) {
        state = canReplace ? .idle : .cannotReplace
    }

    public mutating func setBusy(_ isBusy: Bool, uptime: Double) {
        if isBusy {
            quietSince = nil
        } else if quietSince == nil {
            beginQuiet(uptime)
        }
    }

    /// The two computers connect again after a sleep, and that takes a moment.
    public mutating func woke(uptime: Double) {
        if quietSince != nil { beginQuiet(uptime) }
    }

    public mutating func ready(_ version: String, uptime: Double, date: Date) {
        guard state != .cannotReplace else { return }
        if case .waiting = state {} else { waitingSince = date }
        state = .waiting(version)
        if quietSince != nil { beginQuiet(uptime) }
    }

    public mutating func failed() {
        if state != .cannotReplace { state = .failed }
    }

    /// True once for each quiet period. If the app is still running after that, something kept it from quitting.
    public mutating func shouldInstall(uptime: Double) -> Bool {
        guard case .waiting = state, !hasInstalled, let quietSince, uptime - quietSince >= Self.quietTime else { return false }
        hasInstalled = true
        return true
    }

    /// Nil until the update has waited for long.
    public func menuTitle(date: Date) -> String? {
        guard case .waiting(let version) = state, let waitingSince,
              date.timeIntervalSince(waitingSince) >= Self.menuTime else { return nil }
        return "Update to \(version)"
    }

    /// For the window. `version` is the one that runs.
    public func line(version: String) -> String {
        switch state {
        case .idle: "Version \(version)"
        case .waiting(let new): "Version \(new) is ready"
        case .failed: "The update couldn't be installed."
        case .cannotReplace: "This copy can't update itself. Download the new version."
        }
    }

    /// Whether the user may replace this app without an administrator's password. Otherwise Sparkle would open a window.
    public static func canReplace(_ app: URL) -> Bool {
        let files = FileManager.default, folder = app.deletingLastPathComponent()
        guard !app.pathComponents.contains("AppTranslocation"),
              files.isWritableFile(atPath: app.path), files.isWritableFile(atPath: folder.path) else { return false }
        let owner = try? files.attributesOfItem(atPath: app.path)[.ownerAccountID] as? NSNumber
        return owner?.uint32Value == getuid()
    }

    /// Whether a check ended because an update couldn't be unpacked, verified or installed. A feed that can't be loaded
    /// has the same code as a failed download, so it isn't one of them.
    public static func isFailure(sparkleCode code: Int) -> Bool {
        let cancelled = 4007, putOff = 4008
        return (3000 ..< 5000).contains(code) && code != cancelled && code != putOff
    }

    private mutating func beginQuiet(_ uptime: Double) {
        quietSince = uptime
        hasInstalled = false
    }
}

extension MacOverview {
    /// An update would interrupt something.
    public var isBusyForUpdate: Bool {
        isControlling || !isPaused && [.asking, .connecting, .connected, .lost].contains(connection)
    }
}

extension IMacOverview {
    /// An update would interrupt something. `keepsUnlocked` is the user's setting, which counts while a Mac is connected.
    public func isBusyForUpdate(keepsUnlocked: Bool) -> Bool {
        guard let connected else { return false }
        return connected.isControlling || connected.display != .off || keepsUnlocked
    }
}
