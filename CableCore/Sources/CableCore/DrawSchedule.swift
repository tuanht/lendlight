/// Says when to draw a new frame, so that draws don't keep waiting for the screen in a row.
///
/// The screen shows one draw per refresh. When two frames arrive before the same refresh, the second
/// one waits for the refresh after, the next frame waits behind it, and so on: every frame is a refresh
/// late from then on. That often ends by itself, when a frame comes late. If it doesn't, one frame is
/// drawn only shortly before its refresh. A frame that arrives until then takes its place, and the
/// ones after it are in time again.
///
/// All times are nanoseconds on one clock, which the caller reads.
public struct DrawSchedule: Sendable {
    /// So many draws in a row may wait behind another one. Fewer cost more skipped frames, more cost delay.
    public static let patience = 8
    /// Counting on from an older refresh would be too inexact.
    private static let memory: UInt64 = 250_000_000

    private let interval, lead, shortestLead: UInt64
    private var lastShown: UInt64?
    /// When the draws were made that have not appeared yet.
    private var waiting: [UInt64] = []
    /// How many of the last draws in a row waited behind another one.
    private var behind = 0

    /// `interval` is the time between two refreshes. A planned draw comes `lead` before one, which is
    /// enough also for a slow one. A draw later than `shortestLead` before a refresh surely misses it.
    public init(interval: UInt64, lead: UInt64, shortestLead: UInt64) {
        self.interval = interval
        self.lead = lead
        self.shortestLead = shortestLead
    }

    /// When to draw a frame that is ready now. `now` itself means at once.
    public func timeToDraw(at now: UInt64) -> UInt64 {
        guard let taken = lastTaken(at: now), taken > now else { return now }
        // Never two in a row before this one.
        if behind < Self.patience, taken <= now + interval { return now }
        return max(taken + interval - lead, now)
    }

    public mutating func drawn(at now: UInt64) {
        waiting.removeAll { $0 + Self.memory < now }
        let isBehind = lastTaken(at: now).map { $0 > now } ?? false
        behind = isBehind ? behind + 1 : 0
        waiting.append(now)
    }

    /// The draw of `drawnAt` appeared at `refresh`.
    public mutating func shown(at refresh: UInt64, drawnAt: UInt64) {
        lastShown = max(lastShown ?? 0, refresh)
        // An older one that was not reported doesn't appear any more.
        waiting.removeAll { $0 <= drawnAt }
    }

    /// The refresh that the last draw is for, or nil when that is not known. Each waiting draw takes
    /// the first refresh that it is in time for and that no draw before it takes.
    private func lastTaken(at now: UInt64) -> UInt64? {
        guard let lastShown, now < lastShown + Self.memory else { return nil }
        return waiting.reduce(lastShown) { taken, drawn in
            let ready = max(drawn + shortestLead, lastShown)
            let refresh = lastShown + (ready - lastShown + interval - 1) / interval * interval
            return max(refresh, taken + interval)
        }
    }
}
