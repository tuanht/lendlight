import AppKit
import CableCore

/// Between two copies of this app, a debug build and a release included. Anybody can send them, so they only open the window or end a wait.
enum Call: String {
    /// To the first copy, and its answer once the window is open.
    case open, opened
    /// From a new copy that waits until the one before it is gone.
    case waiting

    var name: Notification.Name { Notification.Name("\(AppIdentifier.release(Bundle.main.bundleIdentifier ?? "")).\(rawValue)") }

    func send() {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, deliverImmediately: true)
    }

    func receive(_ action: @escaping () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { _ in action() }
    }
}

/// Ends this copy of the app if another one runs already and stays, and brings that one's window to the front, except
/// `quietly`. A copy whose arguments make it a test, by `isTest`, has no menu and no window, so it doesn't count.
/// macOS sees to that itself when the app is opened in Finder, but not for `open -n` or a start from the terminal.
/// The exit code is 0, because launchd would otherwise start the iMac's app again and again.
func yieldToFirstCopy(isTest: ([String]) -> Bool, quietly: Bool = false) {
    guard let first = firstCopy(isTest: isTest) else { return }
    guard quietly || bringToFront(first), stays(first) else {
        return log("another copy runs, but it is quitting or doesn't answer, so this one starts")
    }
    log("\(first.localizedName ?? "another copy") runs already, so this one ends")
    exit(0)
}

/// Calls `openWindow` when a second copy yields to this one.
@MainActor
func answerSecondCopies(_ openWindow: @escaping @MainActor () -> Void) {
    _ = Call.open.receive {
        MainActor.assumeIsolated(openWindow)
        Call.opened.send()
    }
}

private func firstCopy(isTest: ([String]) -> Bool) -> NSRunningApplication? {
    guard let identifier = Bundle.main.bundleIdentifier else { return nil }
    // A copy started from the terminal isn't in the list yet.
    let own = getpid()
    return AppIdentifier.both(identifier).flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:)).first {
        // Of two copies that start at the same time, one has to stay.
        $0.processIdentifier != own && ($0.isFinishedLaunching || $0.processIdentifier < own)
            && !isTest(ProcessArguments.of($0.processIdentifier) ?? [])
    }
}

private func bringToFront(_ first: NSRunningApplication) -> Bool {
    var hasAnswered = false
    let observer = Call.opened.receive { hasAnswered = true }
    defer { DistributedNotificationCenter.default().removeObserver(observer) }
    // The first copy may still be starting, so call more than once.
    for _ in 0 ..< 10 where !hasAnswered && isRunning(first) {
        Call.open.send()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    }
    if hasAnswered { first.activate(options: .activateAllWindows) }
    return hasAnswered
}

/// A copy that is quitting may answer as well, and needs up to 2 seconds to be gone.
private func stays(_ first: NSRunningApplication) -> Bool {
    for _ in 0 ..< 25 {
        guard isRunning(first) else { return false }
        usleep(100_000)
    }
    return true
}

private func isRunning(_ app: NSRunningApplication) -> Bool {
    kill(app.processIdentifier, 0) == 0
}
