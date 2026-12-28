import Foundation

/// What the iMac has to get back, kept on disk so that it survives a crash. One value, so that it is never half written.
public struct BrightnessNote: Codable, Equatable, Sendable {
    /// From before following. Nil for what couldn't be read.
    public struct Saved: Codable, Equatable, Sendable {
        public var level: Double?
        public var isAutomatic: Bool?
        /// What the screen read after giving `level` back failed. Another level at the next start was somebody's choice.
        public var leftAt: Double?

        public init(level: Double?, isAutomatic: Bool?, leftAt: Double? = nil) {
            self.level = level
            self.isAutomatic = isAutomatic
            self.leftAt = leftAt
        }
    }

    public var saved: Saved?
    /// The app turned automatic brightness on again, and hasn't seen it on yet.
    public var owesAutomatic: Bool

    public init(saved: Saved? = nil, owesAutomatic: Bool = false) {
        self.saved = saved
        self.owesAutomatic = owesAutomatic
    }

    /// `stored` is what `UserDefaults` returned.
    public init(stored: Any?) {
        self = (stored as? Data).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    /// For `UserDefaults`. Nil when there is nothing to give back.
    public var stored: Data? { self == Self() ? nil : try? JSONEncoder().encode(self) }
}
