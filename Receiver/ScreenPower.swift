import CableCore
import Foundation
import IOKit.pwr_mgt

/// Keeps the iMac and its screen awake, and wakes the screen or sends it to sleep. `IMacScreen` decides when.
final class ScreenPower {
    private let screen = PowerAssertion(.display, reason: "Lendlight shows the picture of a Mac")
    private let system = PowerAssertion(.system, reason: "A Mac can use this iMac over the cable")
    /// macOS wants it back in the next call.
    private var activity = IOPMAssertionID(0)
    private let queue: DispatchQueue
    private var order = WakeOrder()
    private var secondWake: DispatchWorkItem?

    /// Call everything on `queue`.
    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func keepScreenAwake(_ on: Bool) {
        if on { return screen.hold() }
        screen.release()
        order.letGo()
        secondWake?.cancel()
        secondWake = nil
        if activity != 0 { IOPMAssertionRelease(activity) }
        activity = 0
    }

    /// Only its screen may sleep then, so that the iMac still answers.
    func keepSystemAwake(_ on: Bool) {
        on ? system.hold() : system.release()
    }

    func perform(_ action: IMacScreen.Action) {
        switch action {
        case .wake: wake(order.wake(at: Self.seconds))
        case .sleep: sleep()
        }
    }

    func release() {
        keepScreenAwake(false)
        system.release()
    }

    /// The clock of `order`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func wake(_ answer: WakeOrder.Answer) {
        switch answer {
        case .notNow:
            break
        case .now:
            wakeNow()
        case .nowAndAgain(let time):
            wakeNow()
            let again = DispatchWorkItem { [weak self] in self?.wakeNow() }
            secondWake?.cancel()
            secondWake = again
            queue.asyncAfter(deadline: .now() + time, execute: again)
        }
    }

    private func wakeNow() {
        log("waking the screen")
        let result = IOPMAssertionDeclareUserActivity("A Mac shows its picture on this iMac" as CFString, kIOPMUserActiveLocal, &activity)
        if result != kIOReturnSuccess { log("cannot wake the screen (\(result))") }
    }

    private func sleep() {
        log("the Mac's display sleeps, so this screen does too")
        let pmset = Process()
        pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pmset.arguments = ["displaysleepnow"]
        pmset.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.wake(self.order.sleepEnded(at: Self.seconds)) }
        }
        do { try pmset.run() } catch { return log("cannot send the screen to sleep: \(error)") }
        order.sleepStarted()
        // A wake may be waiting for its end.
        queue.asyncAfter(deadline: .now() + 5) { if pmset.isRunning { pmset.terminate() } }
    }
}
