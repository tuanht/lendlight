import CableCore
import Foundation
import IOKit.pwr_mgt

/// Keeps the screen or the Mac from going to sleep by itself, from `hold` to `release`. macOS also ends it with the app.
/// `pmset -g assertions` shows it with `reason`. Use it on one queue only.
final class PowerAssertion {
    enum Kind {
        case display, system

        fileprivate var type: String {
            switch self {
            case .display: kIOPMAssertionTypePreventUserIdleDisplaySleep
            case .system: kIOPMAssertionTypePreventUserIdleSystemSleep
            }
        }
    }

    private let kind: Kind
    private let reason: String
    private var id: IOPMAssertionID?

    init(_ kind: Kind, reason: String) {
        self.kind = kind
        self.reason = reason
    }

    deinit { release() }

    /// Does nothing while it is held. macOS ends it after `time`, even if this app hangs. Nil holds it until `release`.
    func hold(for time: TimeInterval? = nil) {
        guard id == nil else { return }
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithDescription(
            kind.type as CFString, reason as CFString, nil, nil, nil, time ?? 0,
            time == nil ? nil : kIOPMAssertionTimeoutActionTurnOff as CFString, &id)
        guard result == kIOReturnSuccess else { return log("cannot keep the \(kind) awake (\(result))") }
        self.id = id
        log("keeping the \(kind) awake" + (time.map { String(format: " for %.0f seconds", $0) } ?? "") + ": \(reason)")
    }

    func release() {
        guard let id else { return }
        IOPMAssertionRelease(id)
        self.id = nil
        log("the \(kind) may sleep again")
    }
}
