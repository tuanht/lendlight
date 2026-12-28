/// A Retina size of the iMac's screen, in points.
public struct DisplaySize: Equatable, Codable, Sendable {
    public let width, height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// macOS draws every size with two pixels per point.
    public var pixelWidth: Int { 2 * width }
    public var pixelHeight: Int { 2 * height }
}

public enum DisplaySizes {
    /// Exactly the pixels of the iMac's panel.
    public static let standard = DisplaySize(width: 2560, height: 1440)

    /// The sizes of a 27-inch iMac 5K, from Larger Text to More Space.
    public static let all = [
        DisplaySize(width: 1600, height: 900),
        DisplaySize(width: 2048, height: 1152),
        standard,
        DisplaySize(width: 2880, height: 1620),
        DisplaySize(width: 3200, height: 1800),
    ]

    /// Replaces the largest size on Macs whose virtual displays end at 6144 pixels across.
    public static let smallerLargest = DisplaySize(width: 3008, height: 1692)
}
