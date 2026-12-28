import CableCore
import Foundation
import IOKit.pwr_mgt

/// One question on the iMac's screen, from now until its answer or `withdraw`. All calls work from any thread.
final class UserQuestion: @unchecked Sendable {
    // Only used on the main thread.
    private var window: ApprovalWindow?
    private var isWithdrawn = false

    /// Wakes the screen, because nobody could see the question otherwise. `answered` is called on the main thread, at most once.
    init(_ question: ApprovalQuestion, answered: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { [self] in
            guard !isWithdrawn else { return }
            Self.wakeScreen()
            let window = ApprovalWindow(question) { [weak self] in
                self?.window = nil
                answered($0)
            }
            self.window = window
            window.show()
        }
    }

    /// Takes it off the screen without an answer. One that was given just before can still arrive.
    func withdraw() {
        DispatchQueue.main.async { [self] in
            isWithdrawn = true
            window?.withdraw()
            window = nil
        }
    }

    private static func wakeScreen() {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity("A Mac asks to use this iMac" as CFString, kIOPMUserActiveLocal, &id)
        if result != kIOReturnSuccess { log("cannot wake the screen (\(result))") }
    }
}
