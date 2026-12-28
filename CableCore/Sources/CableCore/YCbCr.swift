import simd

/// The way back from YCbCr to RGB: full range, BT.709 matrix. No processor converts pictures with it.
/// The receiver hands `toRGB` to its shader, so the numbers tested here are the ones on the screen.
public enum YCbCr {
    /// For (Y, Cb - 128, Cr - 128).
    public static let toRGB: simd_float3x3 = {
        // The shares of red, green and blue in Y. All else follows from them.
        let red: Float = 0.2126, blue: Float = 0.0722, green = 1 - red - blue
        let cr = 2 * (1 - red), cb = 2 * (1 - blue)
        return simd_float3x3(columns: (
            SIMD3(1, 1, 1),
            SIMD3(0, -cb * blue / green, cb),
            SIMD3(cr, -cr * red / green, 0)))
    }()

    public static func rgb(y: UInt8, cb: UInt8, cr: UInt8) -> SIMD3<UInt8> {
        let color = toRGB * SIMD3(Float(y), Float(cb) - 128, Float(cr) - 128)
        return SIMD3<UInt8>(clamping: SIMD3<Int32>(color.rounded(.toNearestOrAwayFromZero)))
    }
}
