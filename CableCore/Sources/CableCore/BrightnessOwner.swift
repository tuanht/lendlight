import Foundation

/// Decides which Mac the iMac's brightness belongs to, and until when. A short break in the connection doesn't count.
/// All times are in seconds, on a clock that never goes back.
public struct BrightnessOwner: Sendable {
    public enum Command: Equatable, Sendable {
        /// This Mac starts anew. It also ends the one before.
        case begin(Data)
        /// Nobody is connected any more, so the iMac gets back what it had.
        case end
    }

    private static let patience: TimeInterval = 10

    private var publicKey: Data?
    private var lostSince: TimeInterval?

    public init() {}

    /// When to call `tick`.
    public var nextTime: TimeInterval? { lostSince.map { $0 + Self.patience } }

    /// The Mac with this key may use the iMac.
    public mutating func connected(_ publicKey: Data) -> Command? {
        lostSince = nil
        guard publicKey != self.publicKey else { return nil }
        self.publicKey = publicKey
        return .begin(publicKey)
    }

    /// The user doesn't want the picture any more. The connection may stay, and brightness keys work on.
    public func displayTurnedOff() -> Command? {
        publicKey.map(Command.begin)
    }

    /// The connection broke. The same Mac may come back soon.
    public mutating func lost(at time: TimeInterval) {
        if publicKey != nil { lostSince = time }
    }

    /// The connection ended on purpose, on either side.
    public mutating func left() -> Command? {
        lostSince = nil
        guard publicKey != nil else { return nil }
        publicKey = nil
        return .end
    }

    public mutating func tick(at time: TimeInterval) -> Command? {
        guard let nextTime, time >= nextTime else { return nil }
        return left()
    }
}
