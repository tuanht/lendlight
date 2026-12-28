/// The brightness indicator on the iMac: one segment for each step of a brightness key.
public enum IndicatorSegments {
    private static let count = 16

    /// How much of each segment is filled, from 0 to 1.
    public static func fill(_ level: Double) -> [Double] {
        (0 ..< count).map { segment in
            let fill = level * Double(count) - Double(segment)
            return fill > 0 ? min(fill, 1) : 0
        }
    }
}
