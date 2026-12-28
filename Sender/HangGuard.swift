import CableCore
import Foundation

/// A second process that ends this app if it stops altogether while it holds the pointer or a tap. macOS turns off the tap of
/// a stopped app, but leaves the pointer frozen and hidden until the app is gone.
///
/// The process is this app's own program with `flag`. It has no window and no menu, needs no permission, and ends with the app.
final class HangGuard: @unchecked Sendable {
    static let flag = "--input-guard"

    private let process = Process()
    private let pipe = Pipe()

    /// Waits until the process runs, so it is not for the thread of a tap.
    init?(_ program: URL? = Bundle.main.executableURL) {
        process.executableURL = program
        process.arguments = [Self.flag]
        process.standardInput = pipe
        let end = pipe.fileHandleForWriting.fileDescriptor
        // A full pipe must not stop this app, and a guard that is gone must not end it.
        guard fcntl(end, F_SETNOSIGPIPE, 1) == 0, fcntl(end, F_SETFL, O_NONBLOCK) == 0 else { return nil }
        do { try process.run() } catch {
            log("cannot start the guard for the pointer: \(error)")
            return nil
        }
    }

    deinit { try? pipe.fileHandleForWriting.close() }

    /// Call it every `HangWatch.step` seconds. Returns false when the guard is gone.
    func tell(isHolding: Bool) -> Bool {
        var word: UInt8 = isHolding ? 1 : 0
        let count = write(pipe.fileHandleForWriting.fileDescriptor, &word, 1)
        return count == 1 || errno == EAGAIN
    }

    /// The guard's own process. Reads what the app tells until the app is gone.
    static func run() -> Never {
        // Control-C in a terminal reaches this process too, but the app may need a moment to end.
        signal(SIGINT, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        let app = getppid()
        var watch = HangWatch()
        var words = [UInt8](repeating: 0, count: 64)
        while true {
            var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            if poll(&input, 1, Int32(HangWatch.step * 1000)) > 0 {
                let count = read(STDIN_FILENO, &words, words.count)
                // The app ended, or needs no guard any more.
                guard count > 0 else { exit(0) }
                watch.heard(isHolding: words[count - 1] == 1)
            } else if watch.heardNothing() {
                // Another process could have the number once the app is gone.
                if getppid() == app { kill(app, SIGKILL) }
                exit(1)
            }
        }
    }
}
