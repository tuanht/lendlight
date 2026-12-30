import Foundation

/// The payload of a `brightness` message. A level is the position of macOS's own brightness slider, from 0 to 1.
public enum BrightnessMessage: Equatable, Sendable {
    /// The iMac's own automatic brightness, `unknown` when it can't be read.
    public enum Automatic: String, Sendable { case on, off, unknown }

    public enum Following: String, Sendable {
        case none, following
        /// Automatic brightness couldn't be switched off.
        case failed
        /// The user turned automatic brightness on while following.
        case paused
    }

    /// From the Mac: the level that gives the iMac as much light as the Mac's own screen, from 0 to 1. `byKey` when a brightness
    /// key caused it.
    case source(level: Double, byKey: Bool)
    /// From the Mac: there is no level to follow.
    case noSource
    /// From the Mac: a brightness key for the iMac. `count` is 1 or -1. `level` is where the step ends if the iMac follows,
    /// because the Mac's own screen makes the step then.
    case step(count: Int, fine: Bool, level: Double? = nil)
    /// From the iMac: its user set this level there while it follows. The Mac's own screen should get it too.
    case changed(level: Double)
    /// From the Mac: show the iMac's display settings.
    case showSettings
    /// From both: show the picture again.
    case hideSettings
    /// From the iMac.
    case state(automatic: Automatic, following: Following)

    /// Nil for all but `state`.
    public var automatic: Automatic? {
        if case .state(let automatic, _) = self { automatic } else { nil }
    }

    private struct Content: Codable {
        var kind: String
        var level: Double?
        var byKey: Bool?
        var count: Int?
        var fine: Bool?
        var automatic: String?
        var following: String?
    }

    /// Longer than any of these, so that nobody can make the other side read a huge JSON text.
    private static let mostBytes = 4096

    public func encoded() -> Data {
        let content = switch self {
        case .source(let level, let byKey): Content(kind: "source", level: level, byKey: byKey)
        case .noSource: Content(kind: "noSource")
        case .step(let count, let fine, let level): Content(kind: "step", level: level, count: count, fine: fine)
        case .changed(let level): Content(kind: "changed", level: level)
        case .showSettings: Content(kind: "showSettings")
        case .hideSettings: Content(kind: "hideSettings")
        case .state(let automatic, let following):
            Content(kind: "state", automatic: automatic.rawValue, following: following.rawValue)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // Only a level that isn't finite can't be written, and that is no level.
        return try! encoder.encode(content)
    }

    public init(decoding data: Data) throws {
        guard data.count <= Self.mostBytes, let content = try? JSONDecoder().decode(Content.self, from: data),
              let message = Self(content) else { throw WireError.malformed }
        self = message
    }

    private init?(_ content: Content) {
        switch content.kind {
        case "source":
            guard let level = content.level, (0 ... 1).contains(level), let byKey = content.byKey else { return nil }
            self = .source(level: level, byKey: byKey)
        case "noSource":
            self = .noSource
        case "step":
            guard let count = content.count, count == 1 || count == -1, let fine = content.fine else { return nil }
            if let level = content.level, !(0 ... 1).contains(level) { return nil }
            self = .step(count: count, fine: fine, level: content.level)
        case "changed":
            guard let level = content.level, (0 ... 1).contains(level) else { return nil }
            self = .changed(level: level)
        case "showSettings":
            self = .showSettings
        case "hideSettings":
            self = .hideSettings
        case "state":
            guard let automatic = content.automatic.flatMap(Automatic.init(rawValue:)),
                  let following = content.following.flatMap(Following.init(rawValue:)) else { return nil }
            self = .state(automatic: automatic, following: following)
        default:
            return nil
        }
    }
}
