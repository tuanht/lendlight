import Foundation

/// Calls `action` on the main queue for Control-C and `kill`, in place of the immediate end.
/// Works until the result is released.
public func onStopSignals(_ action: @escaping () -> Void) -> [DispatchSourceSignal] {
    [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler(handler: action)
        source.resume()
        return source
    }
}
