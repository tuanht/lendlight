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
    private static let turnedOnKey = "loginItemWasTurnedOn", buildKey = "loginItemBuild", renewingKey = "loginItemIsRenewing"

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
                settings.set(build, forKey: Self.buildKey)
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

    /// So it knows this build.
    public func wasStartedByLaunchd() { settings.set(build, forKey: Self.buildKey) }

    /// Registers this build in place of the one before. macOS ends a copy that launchd started, so call it only in another
    /// one. `pause` waits for a moment, because macOS refuses for a while after it was turned off.
    public func renew(pause: () async -> Void) async {
        // If the app ends in between, the next start goes on.
        settings.set(true, forKey: Self.renewingKey)
        do {
            if service.status == .enabled { try service.unregister() }
        } catch { log("cannot take back Open at login: \(error)") }
        for _ in 0 ..< 20 {
            await pause()
            // The user has turned it on or off meanwhile.
            guard isRenewing else { return }
            if set(true) { return log("Open at login knows this build now") }
        }
    }

    /// Does nothing once it was on. From then on, it stays as the user sets it.
    public func turnOnOnce() {
        if !settings.bool(forKey: Self.turnedOnKey) { set(true) }
    }
}
