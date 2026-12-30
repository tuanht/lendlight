import Foundation

/// The iMac's side of the speed test: an empty answer to each `speedTest` message, as long as the Mac hasn't sent a `mode`.
public struct SpeedTestAnswer: Sendable {
    /// The largest content of one test message.
    public static let mostBytes = 1_048_576

    /// A test belongs before the first `mode`, so it can't slow down a picture.
    private var isOver = false

    public init() {}

    /// Give it every message of an allowed Mac. Returns the answer to a test message, and nil for any other.
    public mutating func receive(_ message: Message) throws -> Message? {
        if message.type == .mode { isOver = true }
        guard message.type == .speedTest else { return nil }
        guard !isOver, (1 ... Self.mostBytes).contains(message.payload.count) else { throw WireError.malformed }
        return Message(type: .speedTest, payload: Data())
    }
}
