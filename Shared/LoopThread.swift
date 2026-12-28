import CableCore
import Foundation

/// A thread with a run loop, for input. Nothing else runs there, so that no other work holds the input up.
final class LoopThread: @unchecked Sendable {
    /// The clock for everything here, which stops while the Mac sleeps.
    static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private var loop: CFRunLoop!

    init(name: String) {
        let isReady = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            // A run loop without a source ends at once.
            var context = CFRunLoopSourceContext()
            CFRunLoopAddSource(loop, CFRunLoopSourceCreate(nil, 0, &context), .commonModes)
            isReady.signal()
            CFRunLoopRun()
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        isReady.wait()
    }

    /// Runs `action` there soon, after everything that was given before. Returns at once.
    func perform(_ action: @escaping () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, action)
        CFRunLoopWakeUp(loop)
    }

    /// Calls `action` there every `interval` seconds. Call it, and invalidate the timer, on this thread.
    func every(_ interval: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in action() }
        timer.tolerance = 0
        RunLoop.current.add(timer, forMode: .common)
        return timer
    }

    /// Calls `action` there once, after `delay` seconds. Call it on this thread.
    func after(_ delay: TimeInterval, _ action: @escaping () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
        timer.tolerance = 0
        RunLoop.current.add(timer, forMode: .common)
    }

    /// Ends the thread after everything that was given before.
    func stop() {
        perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
    }
}
