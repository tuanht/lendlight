import Foundation
import ServiceManagement

/// What `LoginItem` needs of `SMAppService`, so that a test registers nothing.
public protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

/// "Open at login".
@MainActor
public struct LoginItem {
    private nonisolated static let turnedOnKey = "loginItemWasTurnedOn", buildKey = "loginItemBuild", renewingKey = "loginItemIsRenewing"

    private let service: LoginService
    private let settings: UserDefaults
    private let build: String?

    /// `build` tells one build of the app from every other. Only for an agent: launchd remembers the build that was
    /// registered, and refuses to start another one that has no Team ID.
    public init(_ service: LoginService, settings: UserDefaults = .standard, build: String? = nil) {
        self.service = service
        self.settings = settings
        self.build = build
    }

    /// Also while macOS waits for the user's approval, and while it is registered again.
    public var isOn: Bool { service.status == .enabled || needsApproval || isRenewing }
    public var needsApproval: Bool { service.status == .requiresApproval }

    /// Returns whether macOS did it.
    @discardableResult
    public func set(_ on: Bool) -> Bool {
        do {
            if on {
                try service.register()
                settings.set(true, forKey: Self.turnedOnKey)
            } else if service.status != .notRegistered || !isRenewing {
                try service.unregister()
            }
            settings.removeObject(forKey: Self.renewingKey)
            return true
        } catch {
            log("cannot turn Open at login \(on ? "on" : "off"): \(error)")
            return false
        }
    }

    private var isRenewing: Bool { settings.bool(forKey: Self.renewingKey) }

    /// Whether launchd would refuse to start this build. Not while the user has it off.
    public var needsRenewal: Bool {
        guard let build else { return false }
        return isRenewing || service.status == .enabled && settings.string(forKey: Self.buildKey) != build
    }

    /// For the copy that launchd has started: it accepts this build.
    public nonisolated static func wasStartedByLaunchd(build: String?, settings: UserDefaults = .standard) {
        settings.set(build, forKey: buildKey)
    }

    /// Registers this build in place of the one before, until launchd has started a copy of it. The first registration after
    /// an update usually isn't enough: launchd still expects the old build, and notices the new one only when it tries again
    /// after 10 seconds. It ends a copy that launchd started, so call this only in another one. `pause` waits 5 seconds.
    /// With `isFresh`, it was registered just now, so that launchd gets its time first.
    public func renew(isFresh: Bool = false, pause: () async -> Void) async {
        // If the app ends in between, the next start goes on.
        settings.set(true, forKey: Self.renewingKey)
        for attempt in 1 ... 10 {
            if !isFresh || attempt > 1 {
                do {
                    if service.status == .enabled { try service.unregister() }
                    await pause()
                    // The user has turned it on or off meanwhile.
                    guard isRenewing, !Task.isCancelled else { return }
                    try service.register()
                } catch { log("cannot register Open at login again: \(error)") }
            }
            for _ in 0 ..< 5 {
                await pause()
                guard isRenewing, !Task.isCancelled else { return }
                if settings.string(forKey: Self.buildKey) == build {
                    settings.removeObject(forKey: Self.renewingKey)
                    return log("launchd starts this build now, after registering it \(attempt) times")
                }
                // Nothing to wait for if macOS refused.
                if service.status != .enabled { break }
            }
        }
        log("launchd doesn't start this build yet")
    }

    /// Does nothing once it was on. From then on, it stays as the user sets it.
    public func turnOnOnce() {
        if !settings.bool(forKey: Self.turnedOnKey) { set(true) }
    }
}
