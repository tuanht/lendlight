/// A picture that shows any scaling or shift by a single pixel: black and white lines one pixel
/// wide, vertical in the left half and horizontal in the right half. A frame of three lines along
/// the edges, from the outside red, green and blue, shows whether a row or column is missing.
public enum LinePattern {
    /// BGRA, rows without padding.
    public static func bgra(width: Int, height: Int) -> [UInt32] {
        let black: UInt32 = 0xFF00_0000, white: UInt32 = 0xFFFF_FFFF
        let frame: [UInt32] = [0xFFFF_0000, 0xFF00_FF00, 0xFF00_00FF]
        return [UInt32](unsafeUninitializedCapacity: width * height) { pixels, count in
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let edge = min(x, y, width - 1 - x, height - 1 - y)
                    let line = x < width / 2 ? x : y
                    let color = edge < frame.count ? frame[edge] : line.isMultiple(of: 2) ? black : white
                    pixels[y * width + x] = color.littleEndian
                }
            }
            count = width * height
        }
    }
}
