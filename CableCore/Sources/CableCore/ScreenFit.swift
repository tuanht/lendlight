/// Decides when the iMac's own screen takes the size of the picture, so that macOS scales it as it scales the iMac's desktop,
/// and when it gets its own size back.
public struct ScreenFit: Sendable {
    /// The iMac's own size, and the one it has instead.
    private var changed: (from: ShownSize, to: ShownSize)?
    private var wantsOwn = true
    /// `changed` before the last answer.
    private var before: (from: ShownSize, to: ShownSize)?

    public init() {}

    /// The iMac should have its own size, and doesn't yet. Call `show` again soon.
    public var isRestoreDue: Bool { wantsOwn && changed != nil }

    /// Returns the size to change to, or nil when nothing is to do. `picture` is nil when none shows, and `now` while macOS names no screen. Without a Retina size for
    /// it, the iMac has its own.
    public mutating func show(_ picture: PixelSize?, now: ShownSize?, offered: [ShownSize]) -> ShownSize? {
        guard let now else {
            wantsOwn = picture == nil
            return nil
        }
        // The iMac's user picked another size meanwhile, which counts from then on.
        if !isOld(now) { changed = nil }
        let own = changed?.from ?? now
        let wanted = offered.first { $0.isRetina && $0.pixels == picture } ?? own
        wantsOwn = wanted == own
        guard wanted != present(now) else { return nil }
        before = changed
        changed = wanted == own ? nil : (own, wanted)
        return wanted
    }

    /// What the screen shows when macOS says `now`, which can still be the size from before the last change.
    public func present(_ now: ShownSize) -> ShownSize {
        changed.map { isOld(now) ? $0.to : now } ?? now
    }

    private func isOld(_ now: ShownSize) -> Bool {
        guard let changed else { return false }
        return now == changed.to || now == changed.from || now == before?.to
    }

    /// macOS refused the last change.
    public mutating func failed() {
        changed = before
    }
}
