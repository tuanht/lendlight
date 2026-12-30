import Foundation

/// The iMac's side of the speed test: an empty answer to each `speedTest` message, as long as the Mac hasn't sent a `mode`.
public struct SpeedTestAnswer: Sendable {
    /// The largest content of one test message.
    public static let mostBytes = 1_048_576

    /// A test belongs before the first `mode`, so it can't slow down a picture.
    private var isOver = false
    private var answers = 0
    private var hasReported = false
    /// The reads up to the last answer. The ones after it count only once another answer follows.
    private var counted = Reads(), latest = Reads()
    private var answersCounted = 0

    public init() {}

    /// Give it every message of an allowed Mac. Returns the answer to a test message, and nil for any other.
    public mutating func receive(_ message: Message) throws -> Message? {
        if message.type == .mode { isOver = true }
        guard message.type == .speedTest else { return nil }
        guard !isOver, (1 ... Self.mostBytes).contains(message.payload.count) else { throw WireError.malformed }
        answers += 1
        return Message(type: .speedTest, payload: Data())
    }

    /// Call it after each read whose messages went to `receive`. The times are in seconds, from when the data was there until
    /// everything was done, and `cpu` is how long the thread really ran in between.
    public mutating func read(from start: TimeInterval, to end: TimeInterval, cpu: TimeInterval) {
        guard !hasReported, answers > 0 else { return }
        latest.add(from: start, to: end, cpu: cpu)
        guard answers > answersCounted else { return }
        answersCounted = answers
        counted = latest
    }

    /// One line for the log, once after the test, to find out later why a cable looked slow. Nil before that and without a test.
    public mutating func takeReport(hasEnded: Bool = false) -> String? {
        guard isOver || hasEnded, !hasReported else { return nil }
        hasReported = true
        guard answersCounted > 0 else { return nil }
        return "speed test: \(answersCounted) answers in \((counted.end - counted.start).inMilliseconds), "
            + "\(counted.working.inMilliseconds) of it working (\(counted.cpu.inMilliseconds) of CPU time), "
            + "\(counted.count) reads, longest \(counted.longest.inMilliseconds), longest wait \(counted.longestWait.inMilliseconds)"
    }

    private struct Reads {
        var count = 0
        var start: TimeInterval = 0, end: TimeInterval = 0
        var working: TimeInterval = 0, cpu: TimeInterval = 0
        var longest: TimeInterval = 0, longestWait: TimeInterval = 0

        mutating func add(from start: TimeInterval, to end: TimeInterval, cpu: TimeInterval) {
            if count == 0 { self.start = start } else { longestWait = max(longestWait, start - self.end) }
            count += 1
            self.end = end
            working += end - start
            self.cpu += cpu
            longest = max(longest, end - start)
        }
    }
}
