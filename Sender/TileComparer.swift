import CableCore
import Foundation

/// Finds out which tiles really changed. The changes that macOS reports can be larger than that.
struct TileComparer {
    private let sent: SentPicture
    private var rule = CompareRule()
    private let keepsCopy: Bool

    /// `keepsCopy` compares every tile also in full motion, where that costs more than it saves. `hash`
    /// needs it, and `--whole-frames`, because a sample drops the tiles that didn't change.
    init(grid: TileGrid, keepsCopy: Bool) {
        sent = SentPicture(grid: grid)
        self.keepsCopy = keepsCopy
    }

    /// Which of the tiles of one frame to compare. The others go out unseen.
    func tilesToCompare(of candidates: IndexSet) -> IndexSet {
        keepsCopy ? candidates : rule.tilesToCompare(of: candidates)
    }

    /// Call it once for each frame, with all its parts together.
    mutating func finished(candidates: IndexSet, compared: IndexSet, changed: IndexSet) {
        rule.compared(compared.count, of: candidates.count, changed: changed.intersection(compared).count)
    }

    /// Drops the candidates that are the same as when they were last sent. The caller has to send the
    /// rest from this frame. A tile last sent in the other format always counts as changed, and so does
    /// one that is not in `comparing`.
    func changed(in frame: CapturedFrame, candidates: IndexSet, comparing: IndexSet) -> IndexSet {
        frame.withPixels { sent.changed(in: $0, candidates: candidates, comparing: comparing) }
    }

    /// For `--verify`: what the receiver should have when every change up to `frame` was sent.
    func hash(current frame: CapturedFrame) -> Data {
        frame.withPixels { sent.hash(current: $0) }
    }
}
