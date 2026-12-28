import Foundation

/// One part of `--input-test`. Both apps go by the same list, because the iMac hears only that control begins and ends.
public struct InputTestPart: Equatable, Sendable {
    public let name: String
    /// How many it needs at least. With fewer, its numbers say nothing.
    public let movements, scrolls: Int
    /// Otherwise it only prepares the next one.
    public let isMeasured: Bool

    public init(name: String, movements: Int = 0, scrolls: Int = 0, isMeasured: Bool = true) {
        self.name = name
        self.movements = movements
        self.scrolls = scrolls
        self.isMeasured = isMeasured
    }

    /// In their order.
    public static let all = [
        InputTestPart(name: "slow strokes", movements: 1000),
        InputTestPart(name: "fast strokes", movements: 1000),
        InputTestPart(name: "scrolling", scrolls: 400),
        InputTestPart(name: "video", isMeasured: false),
        InputTestPart(name: "strokes during the video", movements: 2000),
    ]

    fileprivate func lacks(_ movements: Int, _ scrolls: Int) -> InputTestLine? {
        guard movements < self.movements || scrolls < self.scrolls || movements + scrolls == 0 else { return nil }
        return InputTestLine(.notTested, "too little data, it needs \(self.movements) movements and \(self.scrolls) scroll steps")
    }
}

/// One line of the test's log.
public struct InputTestLine: Equatable, Sendable {
    public enum Mark: String, Sendable {
        case note = "NOTE", pass = "PASS", fail = "FAIL", notTested = "NOT TESTED"
    }

    public let mark: Mark
    public let text: String

    public init(_ mark: Mark, _ text: String) {
        self.mark = mark
        self.text = text
    }

    fileprivate init(_ isRight: Bool, _ text: String) { self.init(isRight ? .pass : .fail, text) }
}

/// What all parts together say on one Mac.
public struct InputTestResult: Sendable {
    private let expected: Int
    private var complete = 0, isUnclear = false, hasFailed = false

    public init(parts: Int) {
        expected = parts
    }

    /// The lines of one part, which was carried out to its end.
    public mutating func add(_ part: [InputTestLine]) {
        complete += 1
        part.forEach { note($0.mark) }
    }

    /// Something besides the parts.
    public mutating func note(_ mark: InputTestLine.Mark) {
        switch mark {
        case .fail: hasFailed = true
        case .notTested: isUnclear = true
        case .note, .pass: break
        }
    }

    public var hasPassed: Bool { !hasFailed && !isUnclear && complete == expected }

    public var text: String {
        if hasFailed { return "FAIL, see above" }
        if complete != expected { return "NOT TESTED: no FAIL, but only \(complete) of \(expected) parts are complete" }
        return isUnclear ? "NOT TESTED: no FAIL, but too little data, see above" : "PASS"
    }
}

extension SentTally {
    /// Call it when the part is over and the last answers have come. Otherwise the ones under way count as missing.
    public func lines(for part: InputTestPart) -> [InputTestLine] {
        let scrolls = count - movements
        var lines = [InputTestLine(.note, "\(movements) movements and \(scrolls) scroll steps were sent")]
        guard part.isMeasured else { return lines }
        let report = report, lack = part.lacks(movements, scrolls)
        if let lack { lines.append(lack) }
        if lack == nil || !report.isComplete {
            lines.append(InputTestLine(report.isComplete, "\(report.missing) missing, \(report.outOfOrder) out of order"))
        }
        guard lack == nil else { return lines }
        let median = answers.seconds(share: 0.5) ?? .infinity, most = answers.seconds(share: 0.99) ?? .infinity
        lines.append(InputTestLine(median < FeelReport.mostDelay && most < FeelReport.mostDelay99,
                                   String(format: "answers after %.2f ms at the median, %.2f ms for 99%%", median * 1000, most * 1000)))
        lines.append(InputTestLine(.note, String(format: "from the event to the network: %.2f ms at the median, %.2f ms for 99%%",
                                                 (sending.seconds(share: 0.5) ?? 0) * 1000, (sending.seconds(share: 0.99) ?? 0) * 1000)))
        return lines
    }
}

extension PlayedTally {
    /// Nothing about lost packets, because only the Mac knows what it sent.
    public func lines(for part: InputTestPart) -> [InputTestLine] {
        func text(_ rate: EventRate) -> String { rate.perSecond.map { String(format: "%.0f a second", $0) } ?? "no rate" }
        let scrolls = count - movements
        var lines = [InputTestLine(.note, "\(movements) movements, \(text(movementRate)), and \(scrolls) scroll steps, \(text(scrollRate))")]
        guard part.isMeasured else { return lines }
        let lack = part.lacks(movements, scrolls), isNear = distanceError < FeelReport.mostDistance
        if let lack { lines.append(lack) }
        if lack == nil || !isNear {
            lines.append(InputTestLine(isNear, String(format: "the pointer was at most %.2f points away from where the Mac sent it",
                                                      distanceError)))
        }
        guard lack == nil else { return lines }
        let unevenness = report.unevenness99
        lines.append(InputTestLine(unevenness < FeelReport.mostUnevenness,
                                   String(format: "for 99%%, the time between two differs by at most %.2f ms", unevenness * 1000)))
        lines.append(InputTestLine(.note, String(format: "from the arrival until it was played: %.2f ms at the median, %.2f ms for 99%%",
                                                 (playing.seconds(share: 0.5) ?? 0) * 1000, (playing.seconds(share: 0.99) ?? 0) * 1000)))
        return lines
    }
}
