import Foundation

/// The payload of a `mode` message.
public enum ModeMessage: String, Equatable, Sendable {
    /// From the Mac: its picture follows, or it sends none and the iMac shows its own desktop.
    case display, idle
    /// From the iMac: its user wants to see the picture, or the iMac's own desktop.
    case showDisplay, hideDisplay

    private struct Content: Codable {
        let kind: String
    }

    /// Longer than any of these, so that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public func encoded() -> Data {
        // One string can always be written.
        try! JSONEncoder().encode(Content(kind: rawValue))
    }

    public init(decoding data: Data) throws {
        guard data.count <= Self.mostBytes, let content = try? JSONDecoder().decode(Content.self, from: data),
              let message = ModeMessage(rawValue: content.kind) else { throw WireError.malformed }
        self = message
    }
}
