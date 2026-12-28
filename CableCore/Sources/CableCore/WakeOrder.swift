import Foundation

/// Keeps a wake of the screen from being overtaken by the sleep before it: the program that sends the screen to sleep
/// takes a moment, and the screen turns off even a little later. All times are in seconds, on a clock that never goes back.
public struct WakeOrder: Sendable {
    public enum Answer: Equatable, Sendable {
        case notNow, now
        /// Now, and once more after this time.
        case nowAndAgain(after: TimeInterval)
    }

    private static let timeToTurnOff: TimeInterval = 4

    public private(set) var isSleepUnderWay = false
    private var isWakeWaiting = false
    private var lastSleep = -TimeInterval.infinity

    public init() {}

    public mutating func sleepStarted() {
        isSleepUnderWay = true
    }

    /// The program is done. Returns whether to wake the screen again.
    public mutating func sleepEnded(at time: TimeInterval) -> Answer {
        isSleepUnderWay = false
        lastSleep = time
        defer { isWakeWaiting = false }
        return isWakeWaiting ? wake(at: time) : .notNow
    }

    public mutating func wake(at time: TimeInterval) -> Answer {
        if isSleepUnderWay {
            isWakeWaiting = true
            return .notNow
        }
        return time - lastSleep < Self.timeToTurnOff ? .nowAndAgain(after: 2) : .now
    }

    /// Nobody wants the screen awake any more.
    public mutating func letGo() {
        isWakeWaiting = false
    }
}
