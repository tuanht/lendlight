import Foundation

/// Turns the bytes of one connection back into messages, however they were split on the way.
public struct MessageDecoder: Sendable {
    public static let maxPayload = 64 * 1024 * 1024

    /// Starts small for a device that is not approved yet. A higher value counts from the next header read.
    public var limit: Int
    private var buffer = Data()

    public init(limit: Int) {
        self.limit = limit
    }

    /// After a throw the stream cannot be trusted or resynchronised, so the caller must close the connection.
    public mutating func append(_ data: Data) throws -> [Message] {
        buffer.append(data)
        var messages: [Message] = []
        var next = buffer.startIndex
        var pendingSize = 0
        while buffer.endIndex - next >= Message.headerSize {
            // Judged from the header alone, so a hostile length never gets memory reserved for it.
            let (type, length) = try header(at: next)
            let size = Message.headerSize + length
            guard buffer.endIndex - next >= size else {
                pendingSize = size
                break
            }
            messages.append(Message(type: type, payload: Data(buffer[next + Message.headerSize ..< next + size])))
            next += size
        }
        // Dropped once per call: shifting after every message would copy the rest again and again.
        buffer.removeSubrange(buffer.startIndex ..< next)
        // Room for the whole message now, so that its later chunks do not regrow the buffer.
        buffer.reserveCapacity(pendingSize)
        return messages
    }

    public mutating func reset() {
        buffer = Data()
    }

    private func header(at start: Data.Index) throws -> (MessageType, length: Int) {
        let bytes = [UInt8](buffer[start ..< start + Message.headerSize])
        guard bytes[5...].allSatisfy({ $0 == 0 }) else { throw WireError.malformed }
        guard let type = MessageType(rawValue: bytes[4]) else { throw WireError.unknownType }
        let length = bytes[..<4].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length <= min(limit, Self.maxPayload) else { throw WireError.tooLarge }
        return (type, length)
    }
}
