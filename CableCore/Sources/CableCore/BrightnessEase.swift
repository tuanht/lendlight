import Foundation

/// The way from one brightness level to another.
public struct BrightnessEase: Equatable, Sendable {
    public let target: Double
    private let first: Double
    public let duration: TimeInterval
    private let start: TimeInterval

    public init(from first: Double, to target: Double, at start: TimeInterval, over duration: TimeInterval) {
        self.first = first
        self.target = target
        self.start = start
        self.duration = duration
    }

    /// Fast first and slow at the end. With a slow beginning, it would hardly move while new targets keep starting it again.
    public func level(at time: TimeInterval) -> Double {
        guard !isOver(at: time) else { return target }
        let left = 1 - max(0, time - start) / duration
        return target - (target - first) * left * left
    }

    public func isOver(at time: TimeInterval) -> Bool {
        time >= start + duration
    }
}
