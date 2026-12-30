import Foundation

/// What this version of the iMac's app understands beyond the first one, the payload of one `status` message. A Mac that
/// doesn't know this kind ignores it. Without it, a Mac sends nothing that would make an older app close the connection.
public struct IMacFeatures: Codable, Equatable, Sendable {
    /// `brightness` messages.
    public let brightness: Bool
    /// The mode `input` and `input` messages. It says nothing about whether this Mac may control the iMac.
    public let input: Bool
    /// It plays `gesture` events. An app with `input` alone ignores them.
    public let gestures: Bool
    /// `speedTest` messages.
    public let speedTest: Bool

    private static let kind: UInt32 = 3
    /// So that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public init(brightness: Bool, input: Bool, gestures: Bool, speedTest: Bool = false) {
        self.brightness = brightness
        self.input = input
        self.gestures = gestures
        self.speedTest = speedTest
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try values.decodeIfPresent(Bool.self, forKey: .brightness) ?? false
        input = try values.decodeIfPresent(Bool.self, forKey: .input) ?? false
        gestures = try values.decodeIfPresent(Bool.self, forKey: .gestures) ?? false
        speedTest = try values.decodeIfPresent(Bool.self, forKey: .speedTest) ?? false
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // Truth values can always be written.
        return withUnsafeBytes(of: Self.kind.littleEndian) { Data($0) } + (try! encoder.encode(self))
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
