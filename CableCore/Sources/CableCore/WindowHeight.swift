import Foundation

/// The height that a window takes from its content.
public enum WindowHeight {
    /// Always whole. macOS gives a window only whole points, so with 274.5 it would go back and forth between
    /// 274 and 275, until AppKit ends the app.
    public static func fitting(_ ideal: CGFloat, atMost most: CGFloat) -> CGFloat {
        min(ideal.rounded(.up), most.rounded(.down))
    }
}
