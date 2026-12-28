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

    private static let capsLock: UInt32 = 0x070039

    public var isControlling: Bool { router.isControlling }
    /// From `begin` to `removeTap`.
    public private(set) var needsTap = false

    private var router = InputRouter()
    private var scroll = RunningScroll()
    private var heardTime: TimeInterval = 0, aliveTime: TimeInterval = 0, endTime: TimeInterval = 0
    /// After the end, the last sign that a held key is still down.
    private var keyTime: TimeInterval = 0
    private var limitTime: TimeInterval?

    public init() {}

    /// Call it when the tap is there. `held` and `buttons` are down at this moment, without Caps Lock. Control ends after
    /// `limit` in any case. Does nothing while controlling.
    public mutating func begin(edge: ScreenEdge, position: Double, held: Set<UInt32>, buttons: Set<UInt8>, isCapsLockOn: Bool,
                               limit: TimeInterval?, at time: TimeInterval) -> [Command] {
        guard !isControlling else { return [] }
        router.begin(held: held, buttons: buttons)
        needsTap = true
        scroll = RunningScroll()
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
            if case .scroll(let step) = event { scroll.note(step) }
            if let event { commands.append(.send(event)) }
        case .end:
            commands += finish(.shortcut, at: time)
        case .swallow:
            // Without the tap, this Mac would get the next repeat.
            if !isControlling, case .key(_, true, true) = captured { keyTime = time }
        case .toMac:
            break
        }
        return (decision == .toMac, commands + removeTapIfDone(at: time))
    }

    /// A state and no held key: the router would keep the next press from this Mac, which turns it off.
    public mutating func capsLock(isOn: Bool, at time: TimeInterval) -> Answer {
        let commands = checkTimes(at: time)
        guard isControlling else { return (true, commands) }
        return (false, commands + [.send(Self.capsLock(isOn: isOn))])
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
        let last = scroll.cancel()
        return [.ended(reason)] + (last.map { [.send(.scroll($0))] } ?? []) + [.send(.releaseAll)]
    }

    private mutating func removeTapIfDone(at time: TimeInterval) -> [Command] {
        let isKeyOver = !router.hasLeftOverPresses || time - keyTime >= Self.keyPatience
            || time - endTime >= Self.longestKeyPatience
        guard needsTap, !isControlling, isKeyOver,
              !router.hasLeftOverScroll || time - endTime >= Self.scrollPatience else { return [] }
        needsTap = false
        router.eventsMissed()
        return [.removeTap]
    }

    private static func capsLock(isOn: Bool) -> InputEvent { .key(usage: capsLock, isDown: isOn, isRepeat: false) }
}
