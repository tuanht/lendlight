public struct PixelSize: Equatable, Sendable {
    public let width, height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// The size of the picture on its way from the virtual display to the iMac's panel.
public enum StreamSize {
    /// Never more pixels than the panel has: macOS shrinks a larger picture before it is captured.
    public static func toSend(drawn: PixelSize, panel: PixelSize) -> PixelSize {
        guard drawn.width > panel.width || drawn.height > panel.height else { return drawn }
        return fit(drawn, into: panel, multipleOf: 2)
    }

    /// Centered, as large as it fits. The rest of the panel stays free. Neither side of `picture` may be 0.
    public static func place(_ picture: PixelSize, on panel: PixelSize) -> PixelRect {
        let size = fit(picture, into: panel, multipleOf: 1)
        return PixelRect(x: (panel.width - size.width) / 2, y: (panel.height - size.height) / 2,
                         width: size.width, height: size.height)
    }

    /// Fills the panel in one direction, and rounds the other one to the nearest multiple of `step`.
    private static func fit(_ size: PixelSize, into panel: PixelSize, multipleOf step: Int) -> PixelSize {
        func scaled(_ side: Int, by numerator: Int, over denominator: Int) -> Int {
            (2 * side * numerator + step * denominator) / (2 * step * denominator) * step
        }
        if size.width * panel.height >= size.height * panel.width {
            return PixelSize(width: panel.width, height: scaled(size.height, by: panel.width, over: size.width))
        }
        return PixelSize(width: scaled(size.width, by: panel.height, over: size.height), height: panel.height)
    }
}

extension PixelRect {
    /// Larger by `pixels` on every side, but not beyond the edges of a picture of this size.
    public func grown(by pixels: Int, within size: PixelSize) -> PixelRect {
        let left = max(x - pixels, 0), right = min(x + width + pixels, size.width)
        let top = max(y - pixels, 0), bottom = min(y + height + pixels, size.height)
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
