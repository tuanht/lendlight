import AppKit

/// Ends this copy of the app if another one runs already, and brings that one's window to the front. macOS sees to that
/// itself when the app is opened in Finder, but not for `open -n` or a start from the terminal.
func yieldToFirstCopy() {
    // A copy started from the terminal isn't in the list yet.
    let own = getpid()
    guard let identifier = Bundle.main.bundleIdentifier,
          // Of two copies that start at the same time, one has to stay.
          let url = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first(where: {
              $0.processIdentifier != own && ($0.isFinishedLaunching || $0.processIdentifier < own)
          })?.bundleURL else { return }
    let isDone = DispatchSemaphore(value: 0)
    // The first copy gets `applicationShouldHandleReopen`.
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in isDone.signal() }
    _ = isDone.wait(timeout: .now() + 5)
    exit(0)
}
