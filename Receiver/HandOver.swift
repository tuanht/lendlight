import AppKit
import CableCore

/// macOS ends the copy that launchd started when "Open at login" is turned off. A new copy, which launchd doesn't know,
/// takes its place then.
enum HandOver {
    private static let oldCopyKey = "LENDLIGHT_OLD_COPY", windowKey = "LENDLIGHT_OPEN_WINDOW"

    /// Whether launchd started this copy, at login or after a crash. The property list of the agent sets the variable,
    /// and a new copy gets the variables of the old one as well.
    static var isNeeded: Bool { environment["LENDLIGHT_AGENT"] != nil && environment[oldCopyKey] == nil }

    /// Whether the copy before this one had its window open. Nil if there was none.
    static var windowBefore: Bool? { environment[oldCopyKey].map { _ in environment[windowKey] != nil } }

    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// Starts the new copy, which waits until this one is gone. `isReady` gets false if there is none within 10 seconds.
    @MainActor
    static func start(opensWindow: Bool, isReady: @escaping @MainActor (Bool) -> Void) {
        var observer: NSObjectProtocol?
        let finish: @MainActor (Bool) -> Void = { hasNewCopy in
            guard let current = observer else { return }
            DistributedNotificationCenter.default().removeObserver(current)
            observer = nil
            if !hasNewCopy { log("no new copy started, so Open at login stays on") }
            isReady(hasNewCopy)
        }
        // `openApplication` answers only after the wait.
        observer = Call.waiting.receive { MainActor.assumeIsolated { finish(true) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { finish(false) }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.environment = [oldCopyKey: "\(getpid())"]
        if opensWindow { configuration.environment[windowKey] = "1" }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard let error else { return }
            log("cannot start a new copy: \(error)")
            DispatchQueue.main.async { finish(false) }
        }
    }

    /// In the new copy, before the app starts. Ends it if the old one stays after all.
    static func waitForOldCopy() {
        guard let old = environment[oldCopyKey].flatMap(pid_t.init) else { return }
        Call.waiting.send()
        for _ in 0 ..< 100 where kill(old, 0) == 0 { usleep(100_000) }
        guard kill(old, 0) == 0 else { return log("taking over from the copy that launchd started") }
        log("the old copy is still running, so this one ends")
        exit(0)
    }
}
