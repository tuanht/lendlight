import Foundation

/// Decides on the Mac which `source` and `noSource` messages the iMac gets. The app reads the level of its own screen, and
/// sends what `messages` returns. All times are in seconds, on a clock that never goes back.
public struct SourceNews: Sendable {
    /// At most 20 levels a second.
    private static let pause: TimeInterval = 0.05
    /// A closing lid can report 0 before macOS says that it is closed. A screen can also be missing for a moment.
    private static let holdTime: TimeInterval = 1
    private static let lowest = 0.02
    /// How long a brightness key counts as the reason for a change, and how often to look meanwhile.
    private static let keyTime: TimeInterval = 1, keyInterval: TimeInterval = 0.1

    private enum State: Equatable, Sendable {
        case noSource
        case source(Double, byKey: Bool)
    }

    private var isConnected = false, isOn = false, isPaused = false, isAsleep = false
    /// What the screen shows now. Nil until the first reading.
    private var state: State?
    private var changes = LevelChanges(level: nil)
    /// Since when the level is almost 0, or the screen is missing.
    private var lowSince, missingSince: TimeInterval?
    /// `state` waits until the present reading is believed.
    private var isHeld = false
    private var lastKey = -TimeInterval.infinity, lastSource = -TimeInterval.infinity
    /// What the iMac was told last.
    private var told: State?

    public init() {}

    /// Whether `read` is needed. While it is false, nobody has to look at the screen.
    public var isWatching: Bool { isConnected && isOn && !isPaused && !isAsleep }

    // MARK: What happens

    /// The iMac can take messages, or shows the picture again. It gets the present state.
    public mutating func connected() {
        isConnected = true
        forget()
        told = nil
        lastSource = -.infinity
    }

    public mutating func disconnected() {
        isConnected = false
        forget()
    }

    /// The user's setting.
    public mutating func follow(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        forget()
    }

    /// The user turned the iMac's automatic brightness on, and hasn't clicked "Follow Again" yet. The iMac gets no level
    /// meanwhile, because it would turn it off for the first one after a `noSource`.
    public mutating func pause(_ isPaused: Bool) {
        guard isPaused != self.isPaused else { return }
        self.isPaused = isPaused
        forget()
    }

    public mutating func slept() {
        isAsleep = true
        forget()
    }

    public mutating func woke() {
        isAsleep = false
        forget()
        told = nil
    }

    /// A brightness key changes this Mac's own screen.
    public mutating func keyPressed(at time: TimeInterval) {
        lastKey = time
    }

    /// Report it after each message of macOS, when `nextTime` says so, and about once a second. `level` is nil without a
    /// screen.
    public mutating func read(level: Double?, isLidClosed: Bool, at time: TimeInterval) {
        guard isWatching else { return }
        if isLidClosed { return missing() }
        guard let level else {
            guard state != .noSource else { return }
            let since = missingSince ?? time
            missingSince = since
            lowSince = nil
            isHeld = time < since + Self.holdTime
            if !isHeld { missing() }
            return
        }
        missingSince = nil
        lowSince = level < Self.lowest ? lowSince ?? time : nil
        isHeld = lowSince.map { time < $0 + Self.holdTime } ?? false
        if changes.isNew(level) { state = .source(level, byKey: time < lastKey + Self.keyTime) }
    }

    // MARK: What to do

    /// Send these now, in this order.
    public mutating func messages(at time: TimeInterval) -> [BrightnessMessage] {
        guard isConnected, !isAsleep else { return [] }
        guard isOn, !isPaused else { return tellNoSource() }
        guard !isHeld, let state else { return [] }
        guard case .source(let level, let isByKey) = state else { return tellNoSource() }
        guard state != told, time >= lastSource + Self.pause else { return [] }
        told = state
        lastSource = time
        return [.source(level: level, byKey: isByKey)]
    }

    /// When to read the screen and ask for `messages` again, besides the regular look. Nil when there is no hurry.
    public func nextTime(after time: TimeInterval) -> TimeInterval? {
        guard isWatching else { return nil }
        var times: [TimeInterval] = []
        if isHeld { times += [lowSince, missingSince].compactMap { $0 }.map { $0 + Self.holdTime } }
        if !isHeld, case .source = state, state != told { times.append(lastSource + Self.pause) }
        if time < lastKey + Self.keyTime { times.append(time + Self.keyInterval) }
        return times.min().map { max($0, time) }
    }

    /// The next reading counts as the first.
    private mutating func forget() {
        state = nil
        changes = LevelChanges(level: nil)
        lowSince = nil
        missingSince = nil
        isHeld = false
    }

    private mutating func missing() {
        forget()
        state = .noSource
    }

    private mutating func tellNoSource() -> [BrightnessMessage] {
        guard told != .noSource else { return [] }
        told = .noSource
        return [.noSource]
    }
}
