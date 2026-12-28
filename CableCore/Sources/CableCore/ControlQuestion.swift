import Foundation

/// Decides when the iMac asks its user whether a Mac may control it. One question at a time, and a Mac that asks again and
/// again doesn't get more of them. All times are in seconds, on a clock that never goes back.
public struct ControlQuestion: Sendable {
    /// One question on the screen.
    public struct Shown: Equatable, Sendable {
        public let publicKey: Data
        fileprivate let number: Int
    }

    /// From one question to the next.
    private static let pause: TimeInterval = 5

    /// The Mac that waits for the answer.
    private var waiting: Data?
    private var shown: Shown?
    private var count = 0
    private var lastTime = -TimeInterval.infinity

    public init() {}

    /// The Mac with this key wants to control the iMac, and the user never decided about it. Returns when to call `show`. Nil
    /// if it waits already.
    public mutating func wants(_ publicKey: Data, at time: TimeInterval) -> TimeInterval? {
        guard waiting == nil else { return nil }
        waiting = publicKey
        return max(0, lastTime + Self.pause - time)
    }

    /// Returns the question to show now. Nil if the Mac doesn't want it any more, or if one shows already.
    public mutating func show(at time: TimeInterval) -> Shown? {
        guard let waiting, shown == nil, time >= lastTime + Self.pause else { return nil }
        count += 1
        lastTime = time
        shown = Shown(publicKey: waiting, number: count)
        return shown
    }

    /// The Mac doesn't want that any more, or its connection ended. Returns whether a question has to leave the screen.
    public mutating func withdraw(_ publicKey: Data) -> Bool {
        guard waiting == publicKey else { return false }
        waiting = nil
        defer { shown = nil }
        return shown != nil
    }

    /// Returns whether the answer to this question counts.
    public mutating func answered(_ question: Shown) -> Bool {
        guard shown == question else { return false }
        shown = nil
        waiting = nil
        return true
    }
}

/// Which clicks and keys can answer a question of the iMac.
public struct AnswerRule: Sendable {
    /// So long, a click can have been meant for what was there before the question.
    private static let patience: TimeInterval = 0.5

    private let shownAt: TimeInterval

    public init(shownAt: TimeInterval) {
        self.shownAt = shownAt
    }

    /// `time` is when the button or key went down. `isPlayed` is true for the input of a Mac that controls this iMac.
    public func counts(at time: TimeInterval, isPlayed: Bool) -> Bool {
        !isPlayed && time - shownAt >= Self.patience
    }
}
