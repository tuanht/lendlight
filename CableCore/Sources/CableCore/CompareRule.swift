import Foundation

/// Decides which tiles are worth comparing with what was last sent.
///
/// In full motion, comparing only costs time, and so does keeping the copy for it. So once nearly every
/// tile has changed for some frames, only a sample is still compared. The rest is sent as it is. As soon
/// as the sample gets calmer, or few tiles are left, all are compared again.
public struct CompareRule: Sendable {
    /// So many frames in a row have to change nearly everywhere before tiles are skipped.
    public static let patience = 3
    /// With fewer candidates, skipping saves nothing.
    private static let fewest = 480
    /// Every 17th tile, about 6%. It shares no factor with the 50, 64 or 80 columns of the offered sizes, so the sample covers all of them.
    private static let step = 17

    private var inMotion = 0

    public init() {}

    /// Has to be the same sample each time, because only those tiles keep an up-to-date copy.
    public func tilesToCompare(of candidates: IndexSet) -> IndexSet {
        guard inMotion >= Self.patience, candidates.count >= Self.fewest else { return candidates }
        return candidates.filteredIndexSet { $0 % Self.step == 0 }
    }

    /// Call it after each frame: how many tiles there were, how many of them were compared, and how many
    /// of those had changed.
    public mutating func compared(_ compared: Int, of candidates: Int, changed: Int) {
        let isMotion = candidates >= Self.fewest && compared > 0 && changed * 10 >= compared * 9
        inMotion = isMotion ? min(inMotion + 1, Self.patience) : 0
    }
}
