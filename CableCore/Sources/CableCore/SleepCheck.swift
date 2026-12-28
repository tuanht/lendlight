import Foundation

/// Whether the Mac's displays sleep. macOS reports it, but a report can be missing, so this also compares it with the state
/// of the displays. All times are in seconds, on a clock that never goes back and goes on while the Mac sleeps.
public struct SleepCheck: Sendable {
    /// Whom to ask, and what macOS says about them now.
    public enum Displays: Equatable, Sendable {
        case real(areAsleep: Bool)
        /// Only a virtual one of this app. What macOS says about it may never change, so only a change counts.
        case onlyOwn(isAsleep: Bool)
        case none

        /// Whether each one sleeps.
        public init(real: [Bool], own: [Bool]) {
            if !real.isEmpty {
                self = .real(areAsleep: !real.contains(false))
            } else {
                self = own.isEmpty ? .none : .onlyOwn(isAsleep: !own.contains(false))
            }
        }
    }

    /// Two looks closer together count as one.
    private static let betweenLooks: TimeInterval = 0.8
    /// The report and the state of the displays need not change at the same moment.
    private static let timeToSettle: TimeInterval = 3

    public private(set) var isAsleep = false
    private var reportedAt = -TimeInterval.infinity
    private var differsSince: TimeInterval?
    /// Since the last report.
    private var wasOwnAsleep = false

    public init() {}

    public mutating func reported(isAsleep: Bool, at time: TimeInterval) {
        self.isAsleep = isAsleep
        reportedAt = time
        differsSince = nil
        wasOwnAsleep = false
    }

    /// Call it about once a second. Returns whether a report is missing. Then call `reported` in its place.
    public mutating func looked(at displays: Displays, time: TimeInterval) -> Bool {
        let differs: Bool
        switch displays {
        case .real(let areAsleep): differs = areAsleep != isAsleep
        case .onlyOwn(true):
            wasOwnAsleep = true
            differs = false
        case .onlyOwn(false): differs = isAsleep && wasOwnAsleep
        case .none: differs = false
        }
        guard differs else {
            differsSince = nil
            return false
        }
        let since = differsSince ?? time
        differsSince = since
        return time - since >= Self.betweenLooks && time - reportedAt >= Self.timeToSettle
    }

    /// Nobody unlocks a Mac whose displays sleep.
    public var isWokenByUnlocking: Bool { isAsleep }

    /// The whole Mac woke, which it can also do without its displays.
    public func isWokenWithTheMac(_ displays: Displays) -> Bool {
        isAsleep && displays != .real(areAsleep: true)
    }
}
