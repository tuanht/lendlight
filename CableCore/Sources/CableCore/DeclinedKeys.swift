import Foundation

/// The Macs that the iMac's user has just declined. For 5 seconds, they are refused without another question, so that
/// a misbehaving Mac can't cover the screen with questions.
public struct DeclinedKeys: Sendable {
    private static let patience: TimeInterval = 5

    /// When the user declined each public key.
    private var times: [Data: TimeInterval] = [:]

    public init() {}

    /// Call it for each refusal with `declined`. One without a question doesn't make the time longer. `time` is in
    /// seconds, on a clock that never goes back.
    public mutating func add(_ publicKey: Data, at time: TimeInterval) {
        times = times.filter { time - $0.value < Self.patience }
        if times[publicKey] == nil { times[publicKey] = time }
    }

    public func contains(_ publicKey: Data, at time: TimeInterval) -> Bool {
        times[publicKey].map { time - $0 < Self.patience } ?? false
    }
}
