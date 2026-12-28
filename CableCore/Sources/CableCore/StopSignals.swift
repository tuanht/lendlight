import Foundation

/// Calls `action` for these signals, in place of the immediate end. Without more, that is on the main queue for Control-C and
/// `kill`. Works until the result is released.
public func onStopSignals(_ signals: [Int32] = [SIGINT, SIGTERM], on queue: DispatchQueue = .main,
                          _ action: @escaping () -> Void) -> [DispatchSourceSignal] {
    signals.map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
        source.setEventHandler(handler: action)
        source.resume()
        return source
    }
}
