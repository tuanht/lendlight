/// Decides which captured frames count while the capture changes its size, and which of them list their changes rightly.
public struct CaptureOrder: Sendable {
    public enum Use: Equatable, Sendable {
        /// Still in the old size.
        case drop
        /// Its list of changes may not be complete.
        case everything
        case listed
    }

    /// Nil after a start, when every frame has the right size.
    private var size: PixelSize?
    /// macOS has not answered the change yet.
    private var isChanging = false
    /// The change keeps the size, or may keep it, so a frame doesn't tell whether it is from before.
    private var keepsSize = false
    /// The first frame after such a change can still be an old one, so the next one counts as changed everywhere too.
    private var distrustsNext = false
    private var lastSize: PixelSize?
    private var lastFormat: PixelFormat?
    /// No frame of the present size came since the start or the last change. A still screen may never bring one.
    public private(set) var isWaiting = true

    /// For a capture that starts.
    public init() {}

    /// macOS is asked for frames of this size. It can be the same as before, when only the display's size changed.
    public mutating func change(to size: PixelSize) {
        self.size = size
        keepsSize = lastSize == nil || size == lastSize
        isChanging = true
        isWaiting = true
    }

    /// macOS is done with the change, and the frames that it delivered before were reported. Older ones can still come.
    public mutating func changed() {
        isChanging = false
        distrustsNext = keepsSize
    }

    public mutating func frame(_ frameSize: PixelSize, _ format: PixelFormat) -> Use {
        if let size, frameSize != size { return .drop }
        // WebRTC's authors found the list wrong right after a new configuration, and it is missing in the first frame of all.
        let isListed = !isWaiting && !isChanging && !distrustsNext && format == lastFormat
        if !isWaiting { distrustsNext = false }
        if !keepsSize || !isChanging { isWaiting = false }
        lastSize = frameSize
        lastFormat = format
        return isListed ? .listed : .everything
    }
}
