import AppKit

/// Whether another copy of this app runs, a test included. Two of them must not have the keyboard, the trackpad or the
/// connection at the same time.
var isAnotherCopyRunning: Bool {
    guard let identifier = Bundle.main.bundleIdentifier else { return false }
    return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains {
        $0.processIdentifier != getpid() && !$0.isTerminated
    }
}
