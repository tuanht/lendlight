import Foundation

/// Decides which tiles to send and when, so that no queue of old frames builds up.
///
/// It knows only tile numbers. The caller reads the pixels of the returned tiles from the newest
/// captured frame, and calls `acknowledged` once for each frame that the other side confirms.
public struct FramePacer: Sendable {
    private let maxInFlight: Int
    private var inFlight = 0
    /// Changed, but not sent yet.
    private var held = IndexSet()

    /// `maxInFlight` is how many frames may be sent and not yet confirmed. The caller chooses it.
    public init(maxInFlight: Int) {
        self.maxInFlight = maxInFlight
    }

    /// Returns the tiles to send now as one frame, or nil when there is nothing to send or no room.
    public mutating func offer(dirty: IndexSet) -> IndexSet? {
        held.formUnion(dirty)
        guard inFlight < maxInFlight, !held.isEmpty else { return nil }
        inFlight += 1
        defer { held = IndexSet() }
        return held
    }

    /// Returns the tiles held back meanwhile, to send now as one frame.
    public mutating func acknowledged() -> IndexSet? {
        guard inFlight > 0 else { return nil }
        inFlight -= 1
        return offer(dirty: [])
    }

    /// For a new connection: the next offer returns `all`. Frames in flight are forgotten, because
    /// their connection is gone. So don't pass on a confirmation that still comes from it.
    public mutating func reset(all: IndexSet) {
        inFlight = 0
        held = all
    }
}
