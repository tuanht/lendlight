import Foundation

/// This Mac's side while it controls the iMac, and after that until its last held key is let go. The app reports what
/// happens and carries out the commands, in their order. All times are in seconds, on a clock that never goes back.
public struct InputControl: Sendable {
    /// Why control ended.
    public enum End: Equatable, Sendable {
        case shortcut
        /// The pointer went back through the iMac's edge.
        case pushedBack(position: Double)
        /// The iMac's user ended it, or took the permission away.
        case stoppedByIMac
        /// Nothing came from the iMac for `InputDefaults.silence`.
        case silence
        /// The connection ended, or carries the picture now.
        case connection
        /// This Mac is locked, its screens sleep, or another user has it.
        case screenOff
        /// macOS turned the tap off, because this app was too slow.
        case tapStopped
        case noPermission
        case timeLimit
        /// The guard over this app is gone, so nothing would help if the app hung.
        case noGuard
        /// This app itself: it quits, for example.
        case app
    }

    public enum Command: Equatable, Sendable {
        /// Give this Mac its pointer back. It comes before everything else that belongs to the end.
        case ended(End)
        case send(InputEvent)
        /// Call `goOn` after this time.
        case wait(TimeInterval)
        /// Nothing has to be kept from this Mac any more.
        case removeTap
    }

    /// Whether macOS gets the event here, and what to do after that.
    public typealias Answer = (passes: Bool, commands: [Command])

    /// How long the tap waits after the end for the release of a held key, which can be missed.
    public static let keyPatience: TimeInterval = 3
    /// How long it waits at most, while the repeats of that key show that it is still down.
    public static let longestKeyPatience: TimeInterval = 30
    /// How long it waits for the rest of a scroll. Nothing tells when one without momentum is over.
    public static let scrollPatience: TimeInterval = 5
    /// How long it waits for the next step of a gesture, whose end can be missed. At most `longestKeyPatience`.
    public static let gesturePatience: TimeInterval = 5

    private static let capsLock: UInt32 = 0x070039
    private static let controlKeys: [UInt32] = [0x0700E0, 0x0700E4]
    private static let rightArrow: UInt32 = 0x07004F, leftArrow: UInt32 = 0x070050
    private static let downArrow: UInt32 = 0x070051, upArrow: UInt32 = 0x070052
    /// How long Control and the arrow key are down before the next step of a shortcut. macOS can miss keys that nobody holds.
    /// GlassPad holds them for 6 and 16 ms, but its keys don't come over a network, where two can arrive closer together.
    private static let controlHold: TimeInterval = 0.01, arrowHold: TimeInterval = 0.02

    public var isControlling: Bool { router.isControlling }
    /// From `begin` to `removeTap`.
    public private(set) var needsTap = false

    private var router = InputRouter()
    private var scroll = RunningScroll()
    private var gestures = GestureSharing(steps: [])
    /// What the iMac gets of a gesture.
    private var phases = GesturePhases()
    /// Of the swipe that becomes a shortcut, as far as it is known.
    private var swipe: (kind: GestureKind, amount: Double)?
    private var controlHeld: Set<UInt32> = []
    /// The rest of a shortcut, each with the time since the one before it.
    private var strokes: [(event: InputEvent, pause: TimeInterval)] = []
    private var strokeTime: TimeInterval = 0
    private var heardTime: TimeInterval = 0, aliveTime: TimeInterval = 0, endTime: TimeInterval = 0
    /// After the end, the last sign that a held key is still down.
    private var keyTime: TimeInterval = 0
    /// After the end, the last step of a gesture that goes on.
    private var gestureTime: TimeInterval = 0
    private var limitTime: TimeInterval?

    public init() {}

    /// Call it when the tap is there. `held` and `buttons` are down at this moment, without Caps Lock. Control ends after
    /// `limit` in any case. Does nothing while controlling.
    public mutating func begin(edge: ScreenEdge, position: Double?, held: Set<UInt32>, buttons: Set<UInt8>, isCapsLockOn: Bool,
                               gestures: GestureSharing = GestureSharing(steps: []), limit: TimeInterval?,
                               at time: TimeInterval) -> [Command] {
        guard !isControlling else { return [] }
        router.begin(held: held, buttons: buttons, gestures: gestures.kinds)
        needsTap = true
        scroll = RunningScroll()
        self.gestures = gestures
        phases = GesturePhases()
        swipe = nil
        controlHeld = []
        strokes = []
        heardTime = time
        aliveTime = time
        limitTime = limit.map { time + $0 }
        return [.send(.enter(edge: edge, position: position))] + (isCapsLockOn ? [.send(Self.capsLock(isOn: true))] : [])
    }

    /// `event` is what the iMac gets. Nil if it can't be sent: then nobody gets it while controlling.
    public mutating func captured(_ captured: InputRouter.Captured, _ event: InputEvent?, at time: TimeInterval) -> Answer {
        // Not only in `tick`, whose timer may be late. The shortcut ends control anyway, and its K is for nobody.
        var commands = captured == .switchShortcut ? [] : checkTimes(at: time)
        let decision = router.handle(captured)
        switch decision {
        case .toIMac:
            switch event {
            case .key, .button, .scroll: commands += finishStrokes()
            default: break
            }
            switch event {
            case .gesture(let step): commands += gestured(step, at: time)
            case .scroll(let step):
                scroll.note(step)
                commands.append(.send(.scroll(step)))
            case .key(let usage, let isDown, _) where Self.controlKeys.contains(usage):
                if isDown { controlHeld.insert(usage) } else { controlHeld.remove(usage) }
                commands += event.map { [.send($0)] } ?? []
            case let event?: commands.append(.send(event))
            case nil: break
            }
        case .end:
            commands += finish(.shortcut, at: time)
        case .swallow:
            // Without the tap, this Mac would get the next repeat.
            if !isControlling, case .key(_, true, true) = captured { keyTime = time }
            if !isControlling, case .gesture = captured { gestureTime = time }
        case .toMac:
            break
        }
        return (decision == .toMac, commands + removeTapIfDone(at: time))
    }

    /// A state and no held key: the router would keep the next press from this Mac, which turns it off.
    public mutating func capsLock(isOn: Bool, at time: TimeInterval) -> Answer {
        let commands = checkTimes(at: time)
        guard isControlling else { return (true, commands) }
        return (false, commands + finishStrokes() + [.send(Self.capsLock(isOn: isOn))])
    }

    /// The next part of a shortcut that a swipe became.
    public mutating func goOn(at time: TimeInterval) -> [Command] {
        // A timer can be a little early.
        guard let next = strokes.first, time - strokeTime >= next.pause - 0.001 else { return [] }
        strokes.removeFirst()
        strokeTime = time
        return [.send(next.event)] + (strokes.first.map { [.wait($0.pause)] } ?? [])
    }

    /// The next key or click isn't meant to go with Control.
    private mutating func finishStrokes() -> [Command] {
        defer { strokes = [] }
        return strokes.map { .send($0.event) }
    }

    /// Anything came from the iMac.
    public mutating func heard(at time: TimeInterval) {
        heardTime = time
    }

    /// Call it at least every `InputDefaults.aliveEvery` / 2 while `needsTap`.
    public mutating func tick(at time: TimeInterval) -> [Command] {
        var commands = checkTimes(at: time)
        // A little early rather than a whole tick late.
        if isControlling, time - aliveTime >= InputDefaults.aliveEvery * 0.9 {
            aliveTime = time
            commands.append(.send(.alive))
        }
        commands += goOn(at: time)
        return commands + removeTapIfDone(at: time)
    }

    /// Does nothing when not controlling.
    public mutating func end(_ reason: End, at time: TimeInterval) -> [Command] {
        guard isControlling else { return [] }
        router.lost()
        return finish(reason, at: time) + removeTapIfDone(at: time)
    }

    /// Events can have been missed, so what was held is unknown now. The tap must stay away until the next `begin`.
    public mutating func tapStopped(_ reason: End) -> [Command] {
        guard needsTap else { return [] }
        let wasControlling = isControlling
        router.eventsMissed()
        needsTap = false
        return (wasControlling ? finish(reason, at: endTime) : []) + [.removeTap]
    }

    private mutating func checkTimes(at time: TimeInterval) -> [Command] {
        guard isControlling else { return [] }
        let reason: End
        if time - heardTime >= InputDefaults.silence {
            reason = .silence
        } else if let limitTime, time >= limitTime {
            reason = .timeLimit
        } else {
            return []
        }
        router.lost()
        return finish(reason, at: time)
    }

    /// The router has ended control already.
    private mutating func finish(_ reason: End, at time: TimeInterval) -> [Command] {
        endTime = time
        keyTime = time
        gestureTime = time
        // The iMac lets go of what is down.
        strokes = []
        let last = phases.cancelOpen().map(InputEvent.gesture) + (scroll.cancel().map { [.scroll($0)] } ?? [])
        return [.ended(reason)] + (last + [.releaseAll]).map { .send($0) }
    }

    /// What the iMac gets for one step. A step that belongs to no whole gesture is for nobody.
    private mutating func gestured(_ step: GestureStep, at time: TimeInterval) -> [Command] {
        switch gestures.way(of: step.kind) {
        case .steps: return phases.accept(step).map { .send(.gesture($0)) }
        case .shortcut: return shortcut(step, at: time)
        case nil: return []
        }
    }

    private mutating func shortcut(_ step: GestureStep, at time: TimeInterval) -> [Command] {
        if step.phase == .began { swipe = (step.kind, 0) }
        guard let begun = swipe, begun.kind == step.kind else { return [] }
        // The last step may carry nothing.
        let amount = step.amount == 0 ? begun.amount : step.amount
        swipe = step.phase == .ended || step.phase == .cancelled ? nil : (step.kind, amount)
        guard step.phase == .ended, amount != 0 else { return [] }
        let isSideways = step.kind == .swipeSideways
        let arrow = amount > 0 ? (isSideways ? Self.rightArrow : Self.upArrow) : (isSideways ? Self.leftArrow : Self.downArrow)
        func key(_ usage: UInt32, _ isDown: Bool) -> InputEvent { .key(usage: usage, isDown: isDown, isRepeat: false) }
        let before = finishStrokes(), control = Self.controlKeys[0]
        strokes = [(key(arrow, true), Self.controlHold), (key(arrow, false), Self.arrowHold)]
        strokeTime = time
        // The user's own stays down until they let it go.
        guard controlHeld.isEmpty else { return before + [.send(strokes.removeFirst().event), .wait(Self.arrowHold)] }
        strokes.append((key(control, false), Self.controlHold))
        return before + [.send(key(control, true)), .wait(Self.controlHold)]
    }

    private mutating func removeTapIfDone(at time: TimeInterval) -> [Command] {
        let isKeyOver = !router.hasLeftOverPresses || time - keyTime >= Self.keyPatience
            || time - endTime >= Self.longestKeyPatience
        let isGestureOver = !router.hasLeftOverGesture || time - gestureTime >= Self.gesturePatience
            || time - endTime >= Self.longestKeyPatience
        guard needsTap, !isControlling, isKeyOver, isGestureOver,
              !router.hasLeftOverScroll || time - endTime >= Self.scrollPatience else { return [] }
        needsTap = false
        router.eventsMissed()
        return [.removeTap]
    }

    private static func capsLock(isOn: Bool) -> InputEvent { .key(usage: capsLock, isDown: isOn, isRepeat: false) }
}
