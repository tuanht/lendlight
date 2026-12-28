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
    private static let turnedOnKey = "loginItemWasTurnedOn"

    private let service: LoginService
    private let settings: UserDefaults

    public init(_ service: LoginService, settings: UserDefaults = .standard) {
        self.service = service
        self.settings = settings
    }

    /// Also while macOS waits for the user's approval.
    public var isOn: Bool { service.status == .enabled || needsApproval }
    public var needsApproval: Bool { service.status == .requiresApproval }

    /// Returns whether macOS did it.
    @discardableResult
    public func set(_ on: Bool) -> Bool {
        do {
            if on {
                try service.register()
                settings.set(true, forKey: Self.turnedOnKey)
            } else {
                try service.unregister()
            }
            return true
        } catch {
            log("cannot turn Open at login \(on ? "on" : "off"): \(error)")
            return false
        }
    }

    /// Does nothing once it was on. From then on, it stays as the user sets it.
    public func turnOnOnce() {
        if !settings.bool(forKey: Self.turnedOnKey) { set(true) }
    }
}
