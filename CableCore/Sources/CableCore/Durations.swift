import Foundation

/// Collects times for one line of a log.
public struct Durations: Sendable {
    private var nanos: [UInt64] = []

    public init() {}

    public mutating func add(from start: UInt64, to end: UInt64) {
        nanos.append(end > start ? end - start : 0)
    }

    public var count: Int { nanos.count }

    /// This share of the times is no longer than the result, in seconds. Nil without any time.
    public func seconds(share: Double) -> TimeInterval? {
        guard !nanos.isEmpty else { return nil }
        let index = Int((Double(nanos.count) * share).rounded(.up)) - 1
        return Double(nanos.sorted()[min(max(index, 0), nanos.count - 1)]) / 1e9
    }

    /// Median and highest in milliseconds, such as "4.2 / 9.0 ms", or "-" without any time.
    public var text: String {
        guard let highest = nanos.max() else { return "-" }
        let median = nanos.sorted()[nanos.count / 2]
        return String(format: "%.1f / %.1f ms", Double(median) / 1e6, Double(highest) / 1e6)
    }
}
