import Foundation

/// The iMac's answer to the mode `input`, and again when it changes.
public enum InputReadiness: String, Sendable {
    /// The iMac shows its own desktop and takes input.
    case ready
    /// It asks its user whether this Mac may control it.
    case asking
    /// Its user didn't allow that.
    case refused
    /// Its user ended control.
    case stopped
    /// macOS doesn't let the iMac's app play input yet.
    case noPermission
}

/// The payload of a `mode` message.
public enum ModeMessage: Equatable, Sendable {
    /// From the Mac: its picture follows, or it sends none and the iMac shows its own desktop.
    case display, idle
    /// From the Mac: no picture either, and it wants to send input. Only for an iMac whose `IMacFeatures` say `input`.
    case input
    /// From the iMac: its user wants to see the picture, or the iMac's own desktop.
    case showDisplay, hideDisplay
    /// From the iMac.
    case state(InputReadiness)

    private struct Content: Codable {
        let kind: String
        var input: String?
    }

    /// Longer than any of these, so that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public var kind: String {
        switch self {
        case .display: "display"
        case .idle: "idle"
        case .input: "input"
        case .showDisplay: "showDisplay"
        case .hideDisplay: "hideDisplay"
        case .state: "state"
        }
    }

    public func encoded() -> Data {
        var content = Content(kind: kind)
        if case .state(let readiness) = self { content.input = readiness.rawValue }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // Two strings can always be written.
        return try! encoder.encode(content)
    }

    public init(decoding data: Data) throws {
        guard data.count <= Self.mostBytes, let content = try? JSONDecoder().decode(Content.self, from: data) else {
            throw WireError.malformed
        }
        switch content.kind {
        case "display": self = .display
        case "idle": self = .idle
        case "input": self = .input
        case "showDisplay": self = .showDisplay
        case "hideDisplay": self = .hideDisplay
        case "state":
            guard let readiness = content.input.flatMap(InputReadiness.init) else { throw WireError.malformed }
            self = .state(readiness)
        default: throw WireError.malformed
        }
    }
}
