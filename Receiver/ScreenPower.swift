import CableCore
import Foundation
import IOKit.pwr_mgt

/// Keeps the iMac and its screen awake, and wakes the screen or sends it to sleep. `IMacScreen` decides when.
/// Use it on one queue only.
final class ScreenPower {
    private let screen = PowerAssertion(.display, reason: "Lendlight shows the picture of a Mac")
    private let system = PowerAssertion(.system, reason: "A Mac can use this iMac over the cable")
    /// macOS wants it back in the next call.
    private var activity = IOPMAssertionID(0)

    func keepScreenAwake(_ on: Bool) {
        if on { return screen.hold() }
        screen.release()
        endActivity()
    }

    /// Only its screen may sleep then, so that the iMac still answers.
    func keepSystemAwake(_ on: Bool) {
        on ? system.hold() : system.release()
    }

    func perform(_ action: IMacScreen.Action) {
        switch action {
        case .wake: wake()
        case .sleep: sleep()
        }
    }

    func release() {
        keepScreenAwake(false)
        system.release()
    }

    private func wake() {
        log("waking the screen")
        let result = IOPMAssertionDeclareUserActivity("A Mac shows its picture on this iMac" as CFString, kIOPMUserActiveLocal, &activity)
        if result != kIOReturnSuccess { log("cannot wake the screen (\(result))") }
    }

    private func sleep() {
        log("the Mac's display sleeps, so this screen does too")
        let pmset = Process()
        pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pmset.arguments = ["displaysleepnow"]
        do { try pmset.run() } catch { log("cannot send the screen to sleep: \(error)") }
    }

    private func endActivity() {
        if activity != 0 { IOPMAssertionRelease(activity) }
        activity = 0
    }
}
