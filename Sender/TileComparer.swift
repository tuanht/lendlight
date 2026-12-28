import CableCore
import Foundation

/// Finds out which tiles really changed. The changes that macOS reports can be larger than that.
struct TileComparer {
    private let sent: SentPicture

    init(grid: TileGrid) {
        sent = SentPicture(grid: grid)
    }

    /// Drops the candidates that are the same as when they were last sent. The caller has to send the
    /// rest from this frame. A tile last sent in the other format always counts as changed.
    func changed(in frame: CapturedFrame, candidates: IndexSet) -> IndexSet {
        frame.withPixels { sent.changed(in: $0, candidates: candidates) }
    }

    /// For `--verify`: what the receiver should have when every change up to `frame` was sent.
    func hash(current frame: CapturedFrame) -> Data {
        frame.withPixels { sent.hash(current: $0) }
    }
}
