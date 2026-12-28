import Foundation

/// What this version of the iMac's app understands beyond the first one, the payload of one `status` message. A Mac that
/// doesn't know this kind ignores it. Without it, a Mac sends nothing that would make an older app close the connection.
public struct IMacFeatures: Codable, Equatable, Sendable {
    /// `brightness` messages.
    public let brightness: Bool

    private static let kind: UInt32 = 3
    /// So that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public init(brightness: Bool) {
        self.brightness = brightness
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try values.decodeIfPresent(Bool.self, forKey: .brightness) ?? false
    }

    public func encoded() -> Data {
        // One truth value can always be written.
        withUnsafeBytes(of: Self.kind.littleEndian) { Data($0) } + (try! JSONEncoder().encode(self))
    }

    /// Returns nil for a status of another kind.
    public init?(decoding data: Data) throws {
        guard data.count >= 4 else { throw WireError.malformed }
        let kind = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard kind == Self.kind else { return nil }
        guard data.count <= Self.mostBytes,
              let features = try? JSONDecoder().decode(Self.self, from: data.dropFirst(4)) else { throw WireError.malformed }
        self = features
    }
}
