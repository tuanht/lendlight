import Foundation

/// Decides when to send reduced color, and which tiles to send again in full color afterwards.
///
/// Motion that the link can't carry in full color switches to `.nv12`. Waiting only for busy frames
/// to end would not do for the way back: reduced color fits, so the format would change several times
/// a second while a video plays.
public struct ColorPolicy: Sendable {
    private static let busyFrames = 5
    private static let quiet: TimeInterval = 0.15

    private var format = PixelFormat.bgr24
    private var busyInARow = 0
    /// The last frame that was busy or would not have fitted in full color.
    private var lastLoud = -TimeInterval.infinity
    /// Last sent in reduced color.
    private var reduced = IndexSet()

    public init() {}

    /// A picture of another size starts with all of its tiles, so nothing of the one before is left to repair.
    public mutating func startPicture() {
        reduced = []
    }

    /// Call it for each captured frame. Returns the format to capture in from now on.
    public mutating func frameArrived(linkBusy: Bool, fitsFullColor: Bool, at time: TimeInterval) -> PixelFormat {
        busyInARow = linkBusy ? busyInARow + 1 : 0
        if linkBusy || !fitsFullColor { lastLoud = time }
        if format == .bgr24, busyInARow >= Self.busyFrames {
            format = .nv12
        } else {
            returnIfQuiet(at: time)
        }
        return format
    }

    public mutating func sentReduced(_ tiles: IndexSet) {
        reduced.formUnion(tiles)
    }

    /// Returns each tile once. Capture in full color from then on, and send them with the first such frame.
    public mutating func tilesToRepair(at time: TimeInterval) -> IndexSet? {
        returnIfQuiet(at: time)
        guard format == .bgr24, isQuiet(at: time), !reduced.isEmpty else { return nil }
        defer { reduced = [] }
        return reduced
    }

    /// Whether `tilesToRepair` has to be asked regularly. A still screen brings no frames that would do it.
    public var isWaitingForQuiet: Bool { format == .nv12 || !reduced.isEmpty }

    private func isQuiet(at time: TimeInterval) -> Bool { time - lastLoud >= Self.quiet }

    private mutating func returnIfQuiet(at time: TimeInterval) {
        guard format == .nv12, isQuiet(at: time) else { return }
        format = .bgr24
        busyInARow = 0
    }
}
