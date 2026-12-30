import CableCore
import Foundation

/// Only one process may change the brightness. Two would take each other's levels for the iMac's own, and they share the
/// note on disk. A debug build and the release share the lock. It lasts until it is released, or the process ends in any way.
final class BrightnessLock {
    private let file: Int32

    /// Nil while another process has it.
    init?() {
        let name = AppIdentifier.release(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        // Not in the temporary folder, where macOS deletes old files while the app still runs.
        let folder = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            log("cannot create \(folder.path): \(error)")
        }
        let file = open(folder.appending(path: "brightness.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return nil }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            return nil
        }
        self.file = file
    }

    deinit { close(file) }
}
