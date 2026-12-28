import Foundation

/// The numbers are the wire format in docs/PROTOCOL.md, so never renumber them.
public enum MessageType: UInt8, Sendable {
    case hello = 1, welcome, proof, decision, frame, ack, heartbeat
    case requestKeyframe, status, goodbye, brightness, mode, input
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
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: [type.rawValue, 0, 0, 0])
        bytes.append(payload)
        return bytes
    }
}
