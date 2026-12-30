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
///
/// Nothing is changed before the iMac's own values are in the note, and no level is set on a screen that sleeps or is
/// missing, except at quit. What a Mac asks for meanwhile waits until the screen can be read.
public final class BrightnessKeeper {
    private static let frame: TimeInterval = 1.0 / 60
    private static let restoreTime: TimeInterval = 0.5
    private static let dimTime: TimeInterval = 1
    /// As dark as macOS allows. The only level that the app chooses, and only while the Mac's screen sleeps.
    private static let darkest = 0.0
    /// How long a switch may take, and how often the settings are read.
    private static let second: TimeInterval = 1
    /// More than this was the user, not rounding.
    private static let levelTolerance = 0.02
    /// So that the last step of an ease has arrived when the level is read.
    private static let settling: TimeInterval = 0.5
    /// How often a refused level or switch is tried again, about once a second.
    private static let mostTries = 30
    /// How long to wait between tries to turn automatic brightness on after that.
    private static let slowTry: TimeInterval = 60
    /// How often a value is read while the app quits, with a pause after each.
    private static let quitTries = 10

    /// Called with a `state` message when it changed, and once after `begin`.
    public var onState: ((BrightnessMessage) -> Void)?
    /// Show the indicator with this level.
    public var onShow: ((Double) -> Void)?
    /// The user set this level on the iMac while it follows, so the Mac's own screen should get it.
    public var onChanged: ((Double) -> Void)?
    /// macOS refused a level at least once.
    public private(set) var wasLevelRefused = false

    private let panel: BrightnessPanel
    private let write: (BrightnessNote) -> Void
    public private(set) var note: BrightnessNote { didSet { if note != oldValue { write(note) } } }
    /// Only while a Mac is connected.
    private var policy: BrightnessPolicy?
    private var ease: BrightnessEase?
    /// The saved values are on their way back. They stay in the note until they read right.
    private var isGivingBack = false
    /// The first try to bring back the level is running.
    private var isRestoring = false
    private var wasLastLevelRefused = false
    private var levelTries = 0, automaticTries = 0
    private var nextSlowTry: TimeInterval = 0
    /// Where the level was before the running try to bring it back.
    private var levelBeforeTry: Double?
    /// From an earlier session. The screen doesn't show anything newer yet, so it is still owed if following doesn't start.
    private var olderSaved: BrightnessNote.Saved?
    /// Wait until the screen can be read: the newest `source`, and the steps in their order around it.
    private var waiting: [BrightnessMessage] = []
    /// As many fine steps as the whole range has.
    private static let mostWaiting = 64
    private var waitingEase: (level: Double, time: TimeInterval)?
    /// Two polls in a row read about the same level, and none has failed since. Right after waking, it may still be on its way.
    private var isReadable = false
    /// What the last poll read.
    private var lastReading: Double?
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

    private struct Dim {
        /// The level before.
        let level: Double
        /// `note` holds what was before only because of this.
        let hasOwnNote: Bool
    }
    /// The Mac's screen sleeps, so this one is as dark as possible. What the Mac asks for waits.
    private var dim: Dim?

    /// `note` is what the last run left on disk. `write` has to have it on disk when it returns.
    public init(panel: BrightnessPanel, note: BrightnessNote, write: @escaping (BrightnessNote) -> Void) {
        self.panel = panel
        self.note = note
        self.write = write
    }

    // MARK: From the app

    /// Gives back what the last run left behind. Don't let a Mac in before `isReady`.
    public func start(at now: TimeInterval) {
        lastReading = awakeLevel
        isReadable = lastReading != nil
        if note.saved != nil { restore(at: now) } else if note.owesAutomatic { turnAutomaticOn(at: now) }
    }

    /// The first try to give the saved level back is over. What macOS refused is tried again later.
    public var isReady: Bool { !isRestoring }

    /// Automatic brightness should be on again, but only the user can do that now.
    public var needsAutomaticByHand: Bool { note.owesAutomatic && onCheck == nil }

    public var state: BrightnessMessage {
        .state(automatic: automaticReading.map { $0 ? .on : .off } ?? .unknown, following: policy?.following ?? .none)
    }

    /// A Mac is connected.
    public func begin(at now: TimeInterval) {
        if policy != nil { end(at: now) }
        // The Mac may just have woken the screen, so this reading alone isn't believed.
        if !isPolling, ease == nil {
            lastReading = awakeLevel
            isReadable = false
        }
        automaticReading = panel.isAutomatic
        // While it is being given back, the reading is still the old one.
        expectedAutomatic = note.owesAutomatic ? true : isGivingBack ? note.saved?.isAutomatic ?? automaticReading : automaticReading
        policy = BrightnessPolicy(automaticIsOn: expectedAutomatic ?? false)
        // The one known before a sleep could be from long ago.
        knownLevel = ease?.target ?? steadyLevel
        nextPoll = now + Self.second
        reported = nil
        report()
    }

    /// The Mac is gone for good.
    public func end(at now: TimeInterval) {
        waiting = []
        waitingEase = nil
        let dim = dim
        self.dim = nil
        handle(.disconnected, at: now)
        if dim?.hasOwnNote == true { restore(at: now) }
        policy = nil
    }

    /// Makes the screen as dark as possible while a Mac is connected, or brings back the level from before. Call it again about
    /// once a second, because it does nothing while something else is under way.
    public func setDim(_ on: Bool, at now: TimeInterval) {
        on ? startDim(at: now) : endDim(at: now)
        report()
    }

    private func startDim(at now: TimeInterval) {
        guard dim == nil, policy != nil, canSet, !isGivingBack, !note.owesAutomatic, offCheck == nil,
              let level = restingLevel else { return }
        let hasOwnNote = note.saved == nil
        if hasOwnNote { save() }
        dim = Dim(level: level, hasOwnNote: hasOwnNote)
        // It would brighten the screen again.
        if panel.isAutomatic != false { _ = panel.setAutomatic(false) }
        expectedAutomatic = false
        startEase(to: Self.darkest, over: Self.dimTime, at: now)
    }

    private func endDim(at now: TimeInterval) {
        guard let dim else { return }
        self.dim = nil
        nextPoll = now
        if dim.hasOwnNote {
            restore(at: now)
        } else if canSet {
            startEase(to: dim.level, over: Self.restoreTime, at: now)
        } else {
            ease = nil
            waitingEase = (dim.level, Self.restoreTime)
        }
    }

    /// Takes `source`, `noSource` and `step`. The others aren't about the level.
    public func receive(_ message: BrightnessMessage, at now: TimeInterval) {
        if dim != nil { return waitForLight(message) }
        switch message {
        case .source(let level, let byKey):
            dropWaitingSource()
            guard canSet || (note.saved != nil && !isGivingBack) else { return waiting.append(message) }
            handle(.source(level: level, byKey: byKey), at: now)
        case .noSource:
            dropWaitingSource()
            waitingEase = nil
            if policy?.following == .following, ease != nil {
                ease = nil
                levelCheckStart = now + Self.settling
            }
            handle(.noSource, at: now)
        case .step(let count, let isFine, let level):
            // From the middle of an ease, fast presses would move less than a step each.
            guard let current = restingLevel else {
                if waiting.count < Self.mostWaiting { waiting.append(message) }
                return
            }
            handle(.step(count: count, fine: isFine, current: current, level: level), at: now)
        case .changed, .showSettings, .hideSettings, .state: break
        }
    }

    private func waitForLight(_ message: BrightnessMessage) {
        switch message {
        case .source, .noSource:
            dropWaitingSource()
            waiting.append(message)
        case .step:
            if waiting.count < Self.mostWaiting { waiting.append(message) }
        case .changed, .showSettings, .hideSettings, .state: break
        }
    }

    private func dropWaitingSource() {
        waiting.removeAll { if case .source = $0 { true } else { false } }
    }

    /// The app quits, so there is no time for easing. `pause` waits a moment for macOS. What doesn't read right after a few
    /// of them stays on disk for the next start.
    public func giveBackNow(pause: () -> Void) {
        policy = nil
        dim = nil
        offCheck = nil
        onCheck = nil
        if note.saved == nil, let ease { set(ease.target) }
        ease = nil
        waiting = []
        waitingEase = nil
        isRestoring = false
        // No time to wait for a second reading.
        if let level = note.saved?.level, !dropLevelIfMoved(from: awakeLevel) {
            let before = awakeLevel ?? note.saved?.leftAt ?? knownLevel
            let hasArrived = waitUntil({ awakeLevel.map { Self.isNear($0, level) } ?? false }, trying: { set(level) }, pause)
            hasArrived ? dropLevel() : (note.saved?.leftAt = awakeLevel ?? before)
        }
        if note.owesAutomatic || note.saved?.isAutomatic == true {
            oweAutomatic()
            if waitUntil({ panel.isAutomatic == true }, trying: { _ = panel.setAutomatic(true) }, pause) { note.owesAutomatic = false }
        } else if note.saved?.isAutomatic == false {
            let isOff = panel.isAutomatic == false
                || waitUntil({ panel.isAutomatic == false }, trying: { _ = panel.setAutomatic(false) }, pause)
            if isOff { dropAutomatic() }
        }
    }

    private func waitUntil(_ isDone: () -> Bool, trying action: () -> Void, _ pause: () -> Void) -> Bool {
        for _ in 0 ..< Self.quitTries {
            action()
            if isDone() { return true }
            pause()
        }
        return isDone()
    }

    // MARK: Time

    /// Nil when there is nothing to do or to watch.
    public func nextTime(after now: TimeInterval) -> TimeInterval? {
        let times = [ease.map { _ in now + Self.frame }, offCheck, onCheck, isPolling ? nextPoll : nil]
        return times.compactMap { $0 }.min()
    }

    public func tick(at now: TimeInterval) {
        if let ease, awakeLevel == nil {
            interrupt(ease, at: now)
        } else if let ease {
            set(ease.level(at: now))
            if ease.isOver(at: now) {
                self.ease = nil
                levelCheckStart = now + Self.settling
                if isRestoring { finishRestoring(at: now) } else if isGivingBack {
                    checkLevel()
                    giveAutomaticBack(at: now)
                }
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

    private var isPolling: Bool { policy != nil || needsAutomaticByHand || (isGivingBack && !isRestoring) }

    /// Finds what the user did on the iMac.
    private func poll(at now: TimeInterval) {
        let wasReadable = isReadable
        let reading = awakeLevel
        isReadable = reading.map { level in wasReadable || lastReading.map { Self.isNear(level, $0) } == true } ?? false
        lastReading = reading
        if isReadable, !wasReadable { nextSlowTry = now }
        automaticReading = panel.isAutomatic
        // While it is being given back, another reading is still the app's doing, so the policy must not hear of it.
        let isAppsDoing = note.owesAutomatic || (isGivingBack && note.saved?.isAutomatic != nil)
        if !isRestoring, !tryLevelAgain(at: now) { giveAutomaticBack(at: now) }
        // The policy can answer with `save`.
        guard canSet else { return }
        guard dim == nil else {
            // It slept meanwhile, or macOS set another level.
            if ease == nil, !wasLastLevelRefused, let level = awakeLevel, !Self.isNear(level, Self.darkest) {
                startEase(to: Self.darkest, over: Self.dimTime, at: now)
            }
            return
        }
        if !isAppsDoing, offCheck == nil, !isRestoring, let isOn = automaticReading, isOn != expectedAutomatic {
            expectedAutomatic = isOn
            // macOS decides about the level then.
            if isOn { waitingEase = nil }
            handle(.automatic(isOn: isOn), at: now)
        }
        if let waiting = waitingEase, ease == nil { startEase(to: waiting.level, over: waiting.time, at: now) }
        let messages = waiting
        waiting = []
        for message in messages { receive(message, at: now) }
        guard policy != nil, ease == nil, now >= levelCheckStart, let level = awakeLevel else { return }
        guard let known = knownLevel else { return knownLevel = level }
        guard !Self.isNear(level, known) else { return }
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
            // This level is newer than the saved one.
            if isGivingBack { dropLevel() }
            if isRestoring { finishRestoring(at: now) }
            olderSaved = nil
            if canSet { startEase(to: level, over: time, at: now) } else { waitingEase = (level, time) }
        case .show(let level): onShow?(level)
        case .tell(let level): onChanged?(level)
        case .restore: restore(at: now)
        case .forget:
            note.saved = olderSaved
            isGivingBack = olderSaved != nil
            olderSaved = nil
        }
    }

    private func report() {
        guard policy != nil, dim == nil, state != reported else { return }
        reported = state
        onState?(state)
    }

    // MARK: What was before

    private func save() {
        var saved = BrightnessNote.Saved(level: nil, isAutomatic: nil)
        if isGivingBack {
            // The values on disk are still the ones from before following. The present ones are the app's own.
            saved = note.saved ?? saved
            olderSaved = saved.level.map { .init(level: $0, isAutomatic: nil, leftAt: saved.leftAt) }
            saved.leftAt = nil
            isGivingBack = false
            isRestoring = false
            if saved.level != nil {
                ease = nil
                waitingEase = nil
            }
        } else if note.saved != nil {
            return
        }
        saved.level = saved.level ?? restingLevel
        // One reading can fail, and then it would never come back.
        saved.isAutomatic = note.owesAutomatic ? true : saved.isAutomatic ?? panel.isAutomatic ?? expectedAutomatic
        note = BrightnessNote(saved: saved)
        onCheck = nil
    }

    private func restore(at now: TimeInterval) {
        offCheck = nil
        ease = nil
        if let olderSaved { note.saved?.leftAt = olderSaved.leftAt }
        olderSaved = nil
        isGivingBack = true
        levelTries = 0
        automaticTries = 0
        if note.saved?.level != nil, !dropLevelIfMoved(from: steadyLevel) { startGivingLevelBack(at: now) }
        isRestoring = ease != nil
        if !isRestoring { finishRestoring(at: now) }
    }

    /// Only after the level, because macOS would otherwise take it as the user's choice for this light.
    private func finishRestoring(at now: TimeInterval) {
        isRestoring = false
        ease = nil
        checkLevel()
        if note.owesAutomatic || note.saved?.isAutomatic == true { turnAutomaticOn(at: now) } else { giveAutomaticBack(at: now) }
        keep(note.saved)
    }

    // MARK: Giving the level back

    private func startGivingLevelBack(at now: TimeInterval) {
        guard let level = note.saved?.level else { return }
        levelBeforeTry = note.saved?.leftAt ?? awakeLevel ?? knownLevel
        guard canSet, let present = awakeLevel else { return }
        levelTries += 1
        // Setting the present level shows whether macOS accepts one. An ease that is refused all the way would hide for half
        // a second that the user moves the level.
        set(present)
        guard !wasLastLevelRefused else { return }
        startEase(to: level, over: Self.restoreTime, at: now)
        // From here on, a changed level is the app's own.
        note.saved?.leftAt = nil
    }

    /// Whether the level arrived after a try. If not, notes where it was left.
    private func checkLevel() {
        guard let level = note.saved?.level else { return }
        guard canSet, let present = awakeLevel else {
            note.saved?.leftAt = levelBeforeTry
            return
        }
        if Self.isNear(present, level) { return dropLevel() }
        // If the try changed nothing, the older one stays. Otherwise a slow drift would never add up.
        note.saved?.leftAt = levelBeforeTry.flatMap { Self.isNear(present, $0) ? $0 : nil } ?? present
    }

    /// Returns true if a new try has started.
    private func tryLevelAgain(at now: TimeInterval) -> Bool {
        // Without a reading, it would count tries that can't work, and couldn't tell whether somebody changed the level.
        guard isGivingBack, ease == nil, canSet, let level = note.saved?.level, let present = awakeLevel else { return false }
        if Self.isNear(present, level) || levelTries >= Self.mostTries {
            dropLevel()
        } else if !dropLevelIfMoved(from: present) {
            startGivingLevelBack(at: now)
            if ease == nil { checkLevel() }
        }
        return ease != nil
    }

    /// The user, or macOS once automatic brightness is on again, has moved it since. Then it is no longer the app's to set.
    private func dropLevelIfMoved(from present: Double?) -> Bool {
        guard let leftAt = note.saved?.leftAt, let present, !Self.isNear(present, leftAt) else { return false }
        dropLevel()
        return true
    }

    private func dropLevel() {
        var saved = note.saved
        saved?.level = nil
        saved?.leftAt = nil
        keep(saved)
    }

    private func dropAutomatic() {
        var saved = note.saved
        saved?.isAutomatic = nil
        keep(saved)
    }

    /// Ends giving back when nothing is left.
    private func keep(_ saved: BrightnessNote.Saved?) {
        let isEmpty = saved?.level == nil && saved?.isAutomatic == nil
        note.saved = isEmpty ? nil : saved
        if isEmpty { isGivingBack = false }
    }

    /// Reads whether automatic brightness is as it was, and switches it again if not.
    private func giveAutomaticBack(at now: TimeInterval) {
        if note.owesAutomatic {
            guard onCheck == nil else { return }
            checkOn()
            guard automaticReading == false, automaticTries < Self.mostTries || now >= nextSlowTry else { return }
            automaticTries += 1
            nextSlowTry = now + Self.slowTry
            _ = panel.setAutomatic(true)
        } else if isGivingBack, note.saved?.isAutomatic == false {
            if panel.isAutomatic == true, automaticTries < Self.mostTries {
                automaticTries += 1
                _ = panel.setAutomatic(false)
            }
            guard let isOn = panel.isAutomatic, !isOn || automaticTries >= Self.mostTries else { return }
            automaticReading = isOn
            expectedAutomatic = isOn
            dropAutomatic()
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

    private func turnAutomaticOn(at now: TimeInterval) {
        offCheck = nil
        automaticTries = 0
        oweAutomatic()
        _ = panel.setAutomatic(true)
        expectedAutomatic = true
        automaticReading = panel.isAutomatic
        // Not believed at once: it can still read on from before a switch that is under way.
        onCheck = now + Self.second
    }

    /// In one write, so that a crash in between can't lose it.
    private func oweAutomatic() {
        var new = note
        new.owesAutomatic = true
        new.saved?.isAutomatic = nil
        if new.saved?.level == nil { new.saved = nil }
        note = new
    }

    private func checkOn() {
        automaticReading = panel.isAutomatic
        if automaticReading == true { note.owesAutomatic = false }
    }

    // MARK: The level

    /// Where the level is, or will be after the running or waiting ease. Without a reading, it is the last one known before.
    private var restingLevel: Double? { ease?.target ?? waitingEase?.level ?? steadyLevel ?? knownLevel }

    private var canSet: Bool { steadyLevel != nil }

    /// Nil while the level may still be on its way.
    private var steadyLevel: Double? { isReadable ? awakeLevel : nil }

    /// What a sleeping screen reads says nothing.
    private var awakeLevel: Double? { panel.isAsleep ? nil : panel.level }

    private static func isNear(_ level: Double, _ other: Double) -> Bool {
        abs(level - other) <= levelTolerance
    }

    private func startEase(to level: Double, over time: TimeInterval, at now: TimeInterval) {
        waitingEase = nil
        // Without a present level, it would be a jump.
        ease = awakeLevel.map { BrightnessEase(from: $0, to: level, at: now, over: time) }
    }

    /// The screen fell asleep or is gone.
    private func interrupt(_ running: BrightnessEase, at now: TimeInterval) {
        ease = nil
        guard isGivingBack else {
            // After following or a key, nobody waits for the rest of it any more.
            if policy?.following == .following { waitingEase = (running.target, running.duration) }
            return
        }
        // Until here, the app moved it.
        levelBeforeTry = knownLevel
        if isRestoring { finishRestoring(at: now) } else { checkLevel() }
    }

    private func set(_ level: Double) {
        wasLastLevelRefused = !panel.setLevel(level)
        if wasLastLevelRefused { wasLevelRefused = true } else { knownLevel = level }
    }
}
