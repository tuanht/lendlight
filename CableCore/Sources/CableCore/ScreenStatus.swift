import Foundation

/// What the Mac's screen does, the payload of one `status` message. The layout is in docs/PROTOCOL.md.
public enum ScreenStatus: String, Equatable, Sendable {
    case active, locked, asleep
    /// Screen Recording is missing on the Mac, or the capture failed.
    case noPicture

    private struct Content: Codable {
        let screen: String
    }

    private static let kind: UInt32 = 2
    /// Longer than any of these, so that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public func encoded() -> Data {
        // One string can always be written.
        withUnsafeBytes(of: Self.kind.littleEndian) { Data($0) } + (try! JSONEncoder().encode(Content(screen: rawValue)))
    }

    /// Returns nil for a status of another kind.
    public init?(decoding data: Data) throws {
        guard data.count >= 4 else { throw WireError.malformed }
        let kind = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard kind == Self.kind else { return nil }
        guard data.count <= Self.mostBytes, let content = try? JSONDecoder().decode(Content.self, from: data.dropFirst(4)),
              let status = ScreenStatus(rawValue: content.screen) else { throw WireError.malformed }
        self = status
    }
}
