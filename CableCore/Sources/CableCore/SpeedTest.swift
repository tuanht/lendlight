import Foundation

/// What is known about the speed of the cable, towards the iMac.
public enum CableSpeed: Equatable, Sendable {
    case measuring
    case measured(bitsPerSecond: Double)
    /// The test failed or was skipped.
    case unknown
    /// The iMac's app doesn't know the test.
    case outdated
}

/// The Mac's decisions about the short speed test of one connection. It has no clock: the caller passes the time, in seconds,
/// and calls `featuresAreLate` and `limitReached` when `featuresPatience` and `limit` are over.
public struct SpeedTest: Sendable {
    public static let messageBytes = SpeedTestAnswer.mostBytes
    public static let mostUnanswered = 8
    public static let featuresPatience: TimeInterval = 0.25
    /// How long more messages are sent.
    public static let duration: TimeInterval = 0.3
    /// How long the whole test may take.
    public static let limit: TimeInterval = 1.0
    /// Answers that come closer together than this were waiting somewhere, and would give a speed far above the cable's.
    public static let shortestMeasurement: TimeInterval = 0.05

    public private(set) var speed = CableSpeed.measuring
    /// What comes after the test has to wait while this is true.
    public private(set) var isHolding = true

    public private(set) var answers = 0

    private var start: TimeInterval?
    private var unanswered = 0
    private var firstAnswer: TimeInterval = 0, lastAnswer: TimeInterval = 0
    private var longestWait: TimeInterval = 0

    public init() {}

    /// The iMac's features arrived. Returns the number of messages to send now.
    public mutating func heard(knowsTest: Bool, at time: TimeInterval) -> Int {
        guard start == nil else { return 0 }
        guard knowsTest else {
            speed = .outdated
            isHolding = false
            return 0
        }
        // Too late for a test, but the app isn't outdated.
        if speed == .outdated { speed = .unknown }
        guard isHolding else { return 0 }
        start = time
        unanswered = Self.mostUnanswered
        return unanswered
    }

    public mutating func featuresAreLate() {
        guard start == nil, isHolding else { return }
        speed = .unknown
        isHolding = false
    }

    /// Returns the number of messages to send now.
    public mutating func answered(at time: TimeInterval) throws -> Int {
        guard let start, unanswered > 0 else { throw WireError.malformed }
        unanswered -= 1
        // The limit ended the test, and this answer was still on its way.
        guard isHolding else { return 0 }
        if answers == 0 { firstAnswer = time } else { longestWait = max(longestWait, time - lastAnswer) }
        lastAnswer = time
        answers += 1
        if time - start < Self.duration {
            unanswered += 1
            return 1
        }
        if unanswered == 0 { finish() }
        return 0
    }

    public mutating func limitReached() {
        guard start != nil, isHolding else { return }
        finish()
    }

    /// One line for the log, to find out later why a cable looked slow. Nil until the test is over.
    public var report: String? {
        guard !isHolding else { return nil }
        guard let start else {
            return "speed test: skipped, " + (speed == .outdated ? "the iMac's app is too old"
                : "the iMac didn't say in time whether it knows the test")
        }
        var result = "no result"
        if case .measured = speed { result = speed.text }
        let times = " in \((lastAnswer - firstAnswer).inMilliseconds), first after \((firstAnswer - start).inMilliseconds), "
            + "longest wait \(longestWait.inMilliseconds)"
        return "speed test: \(result), \(answers) answers" + (answers > 0 ? times : "")
    }

    private mutating func finish() {
        isHolding = false
        let time = lastAnswer - firstAnswer
        guard answers >= 2, time >= Self.shortestMeasurement else {
            speed = .unknown
            return
        }
        // The first answer only starts the time, so its message doesn't count.
        let bytes = (answers - 1) * Self.messageBytes
        let bits = Double(bytes * 8)
        speed = .measured(bitsPerSecond: bits / time)
    }
}

extension TimeInterval {
    /// For the log.
    var inMilliseconds: String { String(format: "%.1f ms", self * 1000) }
}
