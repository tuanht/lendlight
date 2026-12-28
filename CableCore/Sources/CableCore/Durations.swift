import Foundation

/// Collects times for one line of a log.
public struct Durations: Sendable {
    private var nanos: [UInt64] = []

    public init() {}

    public mutating func add(from start: UInt64, to end: UInt64) {
        nanos.append(end > start ? end - start : 0)
    }

    /// Median and highest in milliseconds, such as "4.2 / 9.0 ms", or "-" without any time.
    public var text: String {
        guard let highest = nanos.max() else { return "-" }
        let median = nanos.sorted()[nanos.count / 2]
        return String(format: "%.1f / %.1f ms", Double(median) / 1e6, Double(highest) / 1e6)
    }
}
