import Foundation

/// Turns the bytes of one connection back into messages, however they were split on the way.
public struct MessageDecoder: Sendable {
    public static let maxPayload = 64 * 1024 * 1024

    /// Starts small for a device that is not approved yet. A higher value counts from the next header read.
    public var limit: Int
    /// The part of the next header that has arrived.
    private var header = Data()
    /// The message whose header is complete.
    private var current: (type: MessageType, length: Int)?
    /// Collected apart from the header and handed over as it is: a whole frame has up to 44 MB,
    /// too much to copy once more.
    private var payload = Data()

    public init(limit: Int) {
        self.limit = limit
    }

    /// How many bytes to read for the rest of the header or of the payload. A reader that takes no more
    /// than this stops exactly at the end of a message.
    public var missing: Int {
        current.map { $0.length - payload.count } ?? Message.headerSize - header.count
    }

    /// After a throw the stream cannot be trusted or resynchronised, so the caller must close the connection.
    public mutating func append(_ data: Data) throws -> [Message] {
        var messages: [Message] = []
        var rest = data
        func take(_ count: Int) -> Data {
            defer { rest = rest.dropFirst(count) }
            return rest.prefix(count)
        }
        while true {
            if current == nil {
                header.append(take(Message.headerSize - header.count))
                guard header.count == Message.headerSize else { return messages }
                // Judged from the header alone, so a hostile length never gets memory reserved for it.
                let (type, length) = try parse([UInt8](header))
                current = (type, length)
                header = Data()
                payload = Data(capacity: length)
            }
            guard let (type, length) = current else { return messages }
            payload.append(take(length - payload.count))
            guard payload.count == length else { return messages }
            messages.append(Message(type: type, payload: payload))
            current = nil
            payload = Data()
        }
    }

    public mutating func reset() {
        header = Data()
        current = nil
        payload = Data()
    }

    private func parse(_ bytes: [UInt8]) throws -> (MessageType, length: Int) {
        guard bytes[5...].allSatisfy({ $0 == 0 }) else { throw WireError.malformed }
        guard let type = MessageType(rawValue: bytes[4]) else { throw WireError.unknownType }
        let length = bytes[..<4].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length <= min(limit, Self.maxPayload) else { throw WireError.tooLarge }
        return (type, length)
    }
}
