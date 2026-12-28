import CableCore
import Foundation
import ServiceManagement

/// What `LoginItem` needs of `SMAppService`, so that a test registers nothing.
protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

/// "Open at login".
@MainActor
struct LoginItem {
    private static let turnedOnKey = "loginItemWasTurnedOn"

    private let service: LoginService
    private let settings: UserDefaults

    init(_ service: LoginService, settings: UserDefaults = .standard) {
        self.service = service
        self.settings = settings
    }

    /// Also while macOS waits for the user's approval.
    var isOn: Bool { service.status == .enabled || needsApproval }
    var needsApproval: Bool { service.status == .requiresApproval }

    func set(_ on: Bool) {
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            log("cannot turn Open at login \(on ? "on" : "off"): \(error)")
        }
    }

    /// Turns it on the first time only. After that, it stays as the user sets it.
    func turnOnOnce() {
        guard !settings.bool(forKey: Self.turnedOnKey) else { return }
        settings.set(true, forKey: Self.turnedOnKey)
        set(true)
    }
}
