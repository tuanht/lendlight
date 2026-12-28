import CryptoKit
import Foundation

/// Encrypts the packets of one connection in both directions, with a counter as nonce.
///
/// Make exactly one for the `SessionKeys` of a connection, and keep it until the connection ends. A second one would start
/// again at 0 and use a nonce twice with the same key, which gives away what was typed. That is why it can't be copied.
public struct SealedInput: ~Copyable, Sendable {
    private static let nonceSize = 12, tagSize = 16

    private let sendKey, receiveKey: SymmetricKey
    /// The next ones. Nil when all are used up.
    private var sendCounter, receiveCounter: UInt64?

    public init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.init(sendKey: sendKey, receiveKey: receiveKey, sendCounter: 0, receiveCounter: 0)
    }

    /// For tests of the last counters.
    init(sendKey: SymmetricKey, receiveKey: SymmetricKey, sendCounter: UInt64, receiveCounter: UInt64) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
        self.sendCounter = sendCounter
        self.receiveCounter = receiveCounter
    }

    /// Gives the nonce, the encrypted packet and the tag. After a throw, close the connection.
    public mutating func seal(_ packet: InputPacket) throws -> Data {
        guard let counter = sendCounter else { throw CountersUsedUp() }
        // Before sealing, so that no failure can lead to the same nonce again.
        sendCounter = Self.next(after: counter)
        let nonce = try ChaChaPoly.Nonce(data: Self.nonce(counter))
        return try ChaChaPoly.seal(packet.encoded(), using: sendKey, nonce: nonce).combined
    }

    /// Throws `WireError.malformed` for anything but the next packet of the other side, and still waits for that one then.
    public mutating func open(_ data: Data) throws -> InputPacket {
        guard let counter = receiveCounter,
              data.count <= Self.nonceSize + InputPacket.mostBytes + Self.tagSize,
              data.prefix(Self.nonceSize) == Self.nonce(counter),
              let box = try? ChaChaPoly.SealedBox(combined: data),
              let plain = try? ChaChaPoly.open(box, using: receiveKey) else { throw WireError.malformed }
        let packet = try InputPacket(decoding: plain)
        receiveCounter = Self.next(after: counter)
        return packet
    }

    /// Four zero bytes and the counter, little-endian.
    private static func nonce(_ counter: UInt64) -> Data {
        Data(count: 4) + withUnsafeBytes(of: counter.littleEndian) { Data($0) }
    }

    private static func next(after counter: UInt64) -> UInt64? {
        counter == .max ? nil : counter + 1
    }
}

/// A connection can't send more packets, because each needs its own nonce.
struct CountersUsedUp: Error {}
