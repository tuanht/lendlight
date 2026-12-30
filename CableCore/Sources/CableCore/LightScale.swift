/// Finds the level at which the iMac gives as much light as the MacBook. The same position of macOS's slider isn't enough: in
/// the middle, an iMac is almost twice as bright, because its light grows evenly with the slider and a MacBook's doesn't.
public struct LightScale: Equatable, Sendable {
    /// What Apple states for the iMac 5K at its highest level.
    private static let iMacNits = 500.0

    /// The MacBook's light at evenly spaced levels from 0 to 1, always rising.
    private let nits: [Double]

    /// `nits` as macOS lists it. Nil if it is no such list.
    public init?(nits: [Double]) {
        guard nits.count > 1, nits[0] >= 0, nits.allSatisfy(\.isFinite),
              zip(nits, nits.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        self.nits = nits
    }

    public func iMacLevel(forMacBook level: Double) -> Double {
        let position = min(max(level, 0), 1) * Double(nits.count - 1)
        let index = min(Int(position), nits.count - 2)
        let light = nits[index] + (nits[index + 1] - nits[index]) * (position - Double(index))
        return min(light / Self.iMacNits, 1)
    }

    public func macBookLevel(forIMac level: Double) -> Double {
        let light = min(max(level * Self.iMacNits, nits[0]), nits[nits.count - 1])
        let index = min((nits.lastIndex { $0 <= light } ?? 0), nits.count - 2)
        return (Double(index) + (light - nits[index]) / (nits[index + 1] - nits[index])) / Double(nits.count - 1)
    }
}
