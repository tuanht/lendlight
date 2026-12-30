import AppKit
import CableCore

/// Whether another copy of this app runs, a test, a debug build or the release included. Two of them must not have the keyboard, the trackpad or the
/// connection at the same time.
var isAnotherCopyRunning: Bool {
    guard let identifier = Bundle.main.bundleIdentifier else { return false }
    return AppIdentifier.both(identifier).flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:)).contains {
        $0.processIdentifier != getpid() && !$0.isTerminated
    }
}
