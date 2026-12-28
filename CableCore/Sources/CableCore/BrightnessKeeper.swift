import Foundation

/// The iMac's own screen, as far as its brightness goes.
public protocol BrightnessPanel: AnyObject {
    /// The position of macOS's brightness slider, from 0 to 1. Nil when it can't be read.
    var level: Double? { get }
    /// Nil when it can't be read.
    var isAutomatic: Bool? { get }
    var isAsleep: Bool { get }
    /// Both return false when macOS refused.
    func setLevel(_ level: Double) -> Bool
    func setAutomatic(_ on: Bool) -> Bool
}

/// Carries out the commands of `BrightnessPolicy` and sees to it that the iMac gets back what it had. It has no clock:
/// call `tick` whenever `nextTime` says so. All times are in seconds.
public final class BrightnessKeeper {
    private static let frame: TimeInterval = 1.0 / 60
    private static let restoreTime: TimeInterval = 0.5
    /// How long a switch may take, and how often the settings are read.
    private static let second: TimeInterval = 1
    /// More than this was the user, not rounding.
    private static let levelTolerance = 0.02
    /// So that the last step of an ease has arrived when the level is read.
    private static let settling: TimeInterval = 0.5

    /// Called with a `state` message when it changed, and once after `begin`.
    public var onState: ((BrightnessMessage) -> Void)?
    /// Show the indicator with this level.
    public var onShow: ((Double) -> Void)?
    /// macOS refused a level at least once.
    public private(set) var wasLevelRefused = false

    private let panel: BrightnessPanel
    private let write: (BrightnessNote) -> Void
    private var note: BrightnessNote { didSet { if note != oldValue { write(note) } } }
    /// Only while a Mac is connected.
    private var policy: BrightnessPolicy?
    private var ease: BrightnessEase?
    /// The ease brings back the saved level.
    private var isRestoring = false
    /// When to read whether automatic brightness is off or on, after the app switched it.
    private var offCheck, onCheck: TimeInterval?
    /// What automatic brightness is if only the app touched it. Another reading was the user.
    private var expectedAutomatic: Bool?
    private var automaticReading: Bool?
    /// The last level that is known to be meant.
    private var knownLevel: Double?
    private var levelCheckStart: TimeInterval = 0
    private var nextPoll: TimeInterval = 0
    private var reported: BrightnessMessage?

    /// `note` is what the last run left on disk. `write` has to have it on disk when it returns.
    public init(panel: BrightnessPanel, note: BrightnessNote, write: @escaping (BrightnessNote) -> Void) {
        self.panel = panel
        self.note = note
        self.write = write
    }

    // MARK: From the app

    /// Gives back what the last run left behind. Don't let a Mac in before `isReady`.
    public func start(at now: TimeInterval) {
        if note.saved != nil { restore(at: now) } else if note.owesAutomatic { turnAutomaticOn(at: now) }
    }

    /// Nothing is being given back.
    public var isReady: Bool { !isRestoring }

    /// Automatic brightness should be on again, but only the user can do that now.
    public var needsAutomaticByHand: Bool { note.owesAutomatic && onCheck == nil }

    public var offset: Double { policy?.offset ?? 0 }

    public var state: BrightnessMessage {
        .state(automatic: automaticReading.map { $0 ? .on : .off } ?? .unknown, following: policy?.following ?? .none)
    }

    /// A Mac is connected, for which the user chose `offset`.
    public func begin(offset: Double, at now: TimeInterval) {
        if policy != nil { end(at: now) }
        automaticReading = panel.isAutomatic
        // While it is being given back, the reading is still the old one.
        expectedAutomatic = note.owesAutomatic ? true : isRestoring ? note.saved?.isAutomatic : automaticReading
        policy = BrightnessPolicy(offset: offset, automaticIsOn: expectedAutomatic ?? false)
        knownLevel = restingLevel
        nextPoll = now + Self.second
        reported = nil
        report()
    }

    /// The Mac is gone for good.
    public func end(at now: TimeInterval) {
        handle(.disconnected, at: now)
        policy = nil
    }

    /// Takes `source`, `noSource` and `step`. The others aren't about the level.
    public func receive(_ message: BrightnessMessage, at now: TimeInterval) {
        switch message {
        case .source(let level, let byKey): handle(.source(level: level, byKey: byKey), at: now)
        case .noSource: handle(.noSource, at: now)
        case .step(let count, let isFine):
            // From the middle of an ease, fast presses would move less than a step each.
            guard let current = restingLevel else { return }
            handle(.step(count: count, fine: isFine, current: current), at: now)
        case .showSettings, .hideSettings, .state: break
        }
    }

    /// The app quits, so there is no time for easing.
    public func giveBackNow() {
        policy = nil
        offCheck = nil
        if let saved = note.saved {
            if let level = saved.level { set(level) }
            finishRestoring(at: 0)
        } else {
            if let ease { set(ease.target) }
            if note.owesAutomatic { _ = panel.setAutomatic(true) }
        }
        ease = nil
        onCheck = nil
        // Otherwise the next start tries again.
        if note.owesAutomatic, panel.isAutomatic == true { note.owesAutomatic = false }
    }

    // MARK: Time

    /// Nil when there is nothing to do or to watch.
    public func nextTime(after now: TimeInterval) -> TimeInterval? {
        let times = [ease.map { _ in now + Self.frame }, offCheck, onCheck, isPolling ? nextPoll : nil]
        return times.compactMap { $0 }.min()
    }

    public func tick(at now: TimeInterval) {
        if let ease {
            set(ease.level(at: now))
            if ease.isOver(at: now) {
                self.ease = nil
                levelCheckStart = now + Self.settling
                if isRestoring { finishRestoring(at: now) }
            }
        }
        if let time = offCheck, now >= time {
            offCheck = nil
            checkOff(at: now)
        }
        if let time = onCheck, now >= time {
            onCheck = nil
            checkOn()
        }
        if isPolling, now >= nextPoll {
            nextPoll = now + Self.second
            poll(at: now)
        }
        report()
    }

    private var isPolling: Bool { policy != nil || needsAutomaticByHand }

    /// Finds what the user did on the iMac.
    private func poll(at now: TimeInterval) {
        automaticReading = panel.isAutomatic
        if note.owesAutomatic {
            // Off is still the app's doing then, so the policy must not hear of it.
            if onCheck == nil { checkOn() }
        } else if offCheck == nil, !isRestoring, let isOn = automaticReading, isOn != expectedAutomatic {
            expectedAutomatic = isOn
            handle(.automatic(isOn: isOn), at: now)
        }
        guard policy != nil, ease == nil, now >= levelCheckStart, !panel.isAsleep, let level = panel.level else { return }
        guard let known = knownLevel else { return knownLevel = level }
        guard abs(level - known) > Self.levelTolerance else { return }
        knownLevel = level
        handle(.changedOnIMac(level: level), at: now)
    }

    // MARK: Commands

    private func handle(_ event: BrightnessPolicy.Event, at now: TimeInterval) {
        for command in policy?.handle(event) ?? [] { perform(command, at: now) }
        report()
    }

    private func perform(_ command: BrightnessPolicy.Command, at now: TimeInterval) {
        switch command {
        case .save: save()
        case .setAutomatic(true): turnAutomaticOn(at: now)
        case .setAutomatic(false): turnAutomaticOff(at: now)
        case .askUser: break // `following` in the state says it.
        case .ease(let level, let time):
            if isRestoring { finishRestoring(at: now) }
            startEase(to: level, over: time, at: now)
        case .show(let level): onShow?(level)
        case .restore: restore(at: now)
        case .forget: note.saved = nil
        }
    }

    private func report() {
        guard policy != nil, state != reported else { return }
        reported = state
        onState?(state)
    }

    // MARK: What was before

    private func save() {
        if isRestoring {
            // The values on disk are still the ones from before following. The present ones are the app's own.
            isRestoring = false
            ease = nil
        }
        guard note.saved == nil else { return }
        let isAutomatic = note.owesAutomatic ? true : panel.isAutomatic
        note = BrightnessNote(saved: .init(level: restingLevel, isAutomatic: isAutomatic))
        onCheck = nil
    }

    private func restore(at now: TimeInterval) {
        offCheck = nil
        isRestoring = true
        if let level = note.saved?.level { startEase(to: level, over: Self.restoreTime, at: now) } else { ease = nil }
        if ease == nil { finishRestoring(at: now) }
    }

    /// Only after the level, because macOS would otherwise take it as the user's choice for this light.
    private func finishRestoring(at now: TimeInterval) {
        isRestoring = false
        ease = nil
        switch note.saved?.isAutomatic {
        case true?:
            turnAutomaticOn(at: now)
        case false?:
            if panel.isAutomatic != false { _ = panel.setAutomatic(false) }
            expectedAutomatic = false
            note.saved = nil
        case nil:
            note.saved = nil
        }
    }

    // MARK: Automatic brightness

    private func turnAutomaticOff(at now: TimeInterval) {
        guard panel.setAutomatic(false) else { return switchFailed(at: now) }
        automaticReading = panel.isAutomatic
        if automaticReading == false { return isOff(at: now) }
        offCheck = now + Self.second
    }

    private func checkOff(at now: TimeInterval) {
        automaticReading = panel.isAutomatic
        automaticReading == false ? isOff(at: now) : switchFailed(at: now)
    }

    private func isOff(at now: TimeInterval) {
        expectedAutomatic = false
        handle(.automatic(isOn: false), at: now)
    }

    private func switchFailed(at now: TimeInterval) {
        // First, so that a late switch can't leave it off.
        turnAutomaticOn(at: now)
        handle(.switchFailed, at: now)
    }

    /// From here on, the note alone sees to it, whatever happens to the saved values.
    private func turnAutomaticOn(at now: TimeInterval) {
        offCheck = nil
        note = BrightnessNote(owesAutomatic: true)
        _ = panel.setAutomatic(true)
        expectedAutomatic = true
        automaticReading = panel.isAutomatic
        // Not believed at once: it can still read on from before a switch that is under way.
        onCheck = now + Self.second
    }

    private func checkOn() {
        automaticReading = panel.isAutomatic
        if automaticReading == true { note.owesAutomatic = false }
    }

    // MARK: The level

    /// Where the level is, or will be after the running ease.
    private var restingLevel: Double? { ease?.target ?? panel.level }

    private func startEase(to level: Double, over time: TimeInterval, at now: TimeInterval) {
        // Without a present level, it would be a jump.
        ease = panel.level.map { BrightnessEase(from: $0, to: level, at: now, over: time) }
    }

    private func set(_ level: Double) {
        if !panel.setLevel(level) { wasLevelRefused = true }
        knownLevel = level
    }
}
