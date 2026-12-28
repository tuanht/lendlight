import CryptoKit
import Foundation

/// Both directions of one connection's input: numbers the packets, seals them and opens those of the other side.
///
/// Make exactly one for a connection, as soon as the iMac allowed it, and keep it when the mode changes, for the reason in
/// `SealedInput`. Use it on one queue only.
public final class InputLine {
    private var sealed: SealedInput
    private var sequence: UInt32 = 0

    public convenience init(_ keys: SessionKeys) {
        self.init(sendKey: keys.send, receiveKey: keys.receive)
    }

    public init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        sealed = SealedInput(sendKey: sendKey, receiveKey: receiveKey)
    }

    /// `nanos` is the time of the event on this computer's clock. After a throw, close the connection.
    public func seal(_ event: InputEvent, nanos: UInt64) throws -> (packet: InputPacket, message: Message) {
        sequence &+= 1
        let packet = InputPacket(sequence: sequence, nanos: nanos, event: event)
        return (packet, Message(type: .input, payload: try sealed.seal(packet)))
    }

    /// Open every packet that arrives, also one that is not wanted any more, because each has to be the next one.
    public func open(_ payload: Data) throws -> InputPacket {
        try sealed.open(payload)
    }
}
