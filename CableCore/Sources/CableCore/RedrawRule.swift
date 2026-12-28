/// Decides whether to draw a frame again soon when macOS did not report it as shown.
///
/// Each frame gets this only a few times. If that doesn't help, the screen is probably off or the
/// window is covered, and then a slow retry is enough.
public struct RedrawRule: Sendable {
    public static let mostRepeats = 3

    private var frame: UInt32 = 0
    private var repeats = 0

    public init() {}

    /// `newest` is the frame in the picture now. An older one needs no repeat, because the newer
    /// one is drawn anyway.
    public mutating func repeatsSoon(_ frame: UInt32, newest: UInt32) -> Bool {
        guard frame == newest else { return false }
        if frame != self.frame {
            self.frame = frame
            repeats = 0
        }
        guard repeats < Self.mostRepeats else { return false }
        repeats += 1
        return true
    }
}
