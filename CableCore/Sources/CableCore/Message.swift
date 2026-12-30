import Foundation

/// The numbers are the wire format in docs/PROTOCOL.md, so never renumber them.
public enum MessageType: UInt8, Sendable {
    case hello = 1, welcome, proof, decision, frame, ack, heartbeat
    case requestKeyframe, status, goodbye, brightness, mode, input, speedTest
}

public enum WireError: Error, Sendable {
    case tooLarge, unknownType, malformed
}

public struct Message: Equatable, Sendable {
    static let headerSize = 8

    public let type: MessageType
    public let payload: Data

    public init(type: MessageType, payload: Data) {
        self.type = type
        self.payload = payload
    }

    public func encoded() -> Data {
        var bytes = Data(capacity: Self.headerSize + payload.count)
        bytes.append(encodedHeader)
        bytes.append(payload)
        return bytes
    }

    /// The bytes before the payload. For a large payload, sending the two one after the other
    /// saves the copy that `encoded` makes.
    public var encodedHeader: Data {
        assert(payload.count <= MessageDecoder.maxPayload, "the other side would refuse this message")
        var bytes = Data(capacity: Self.headerSize)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: [type.rawValue, 0, 0, 0])
        return bytes
    }

    /// Confirms this frame and all before it.
    public static func ack(_ frame: UInt32) -> Message {
        Message(type: .ack, payload: withUnsafeBytes(of: frame.littleEndian) { Data($0) })
    }

    /// The frame number in an `ack`.
    public func acknowledgedFrame() throws -> UInt32 {
        guard type == .ack, payload.count == 4 else { throw WireError.malformed }
        return payload.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
    }
}
