import CoreGraphics
import Foundation

/// What the iMac plays while a Mac controls it, and lets go when that ends. All times are in seconds, on a clock that never
/// goes back, and all places in the coordinates of `CGEvent`, with y downwards.
public struct InputPlayback: Sendable {
    public enum Action: Equatable, Sendable {
        case post(Played)
        /// Apart from the others, because it takes calls that macOS keeps to itself. `flags` as in `Played`.
        case gesture(GestureStep, at: CGPoint, flags: UInt64)
        /// For the Mac.
        case answer(InputEvent)
        /// Tell macOS that somebody uses this iMac, which also wakes its screen.
        case declareUse
    }

    /// macOS knows 32.
    private static let mostButtons: UInt8 = 32
    private static let useEvery: TimeInterval = 30
    /// How long macOS may take until it reports a place where the pointer was put.
    private static let lag: TimeInterval = 0.1

    /// From `enter` until control ends.
    public private(set) var isControlled = false
    /// How far the pointer went without the Mac, all together: by the iMac's own mouse, or because macOS moved it further than
    /// it was told. Only a test reads it.
    public private(set) var drift = CGVector.zero

    /// The one that goes on.
    public var openGesture: GestureKind? { phases.openKind }

    private var held = HeldInput()
    private var scroll = RunningScroll()
    private var phases = GesturePhases()
    private var screens: [CGRect] = [], main = CGRect.zero
    private var pointer = RemotePointer(screens: [])
    private var crossing = EdgeCrossing(edge: .left, screen: .zero, span: 0 ... 0)
    /// Where the pointer was put last.
    private var place: CGPoint?
    /// Where it was before, with the time when it left. macOS may still report these.
    private var left: [(time: TimeInterval, place: CGPoint)] = []
    private var moveTime: TimeInterval?
    private var heardTime: TimeInterval = 0, aliveTime: TimeInterval = 0, useTime: TimeInterval = 0

    public init() {}

    /// Call it before `enter`, and when the screens change. The Mac is beside `main`.
    public mutating func use(screens: [CGRect], main: CGRect) {
        guard screens != self.screens || main != self.main else { return }
        self.screens = screens
        self.main = main
        pointer = RemotePointer(screens: screens)
    }

    /// Returns nil when nobody is in control. The Mac gets no answer then, notices that, and has to begin again.
    /// `actual` is where macOS says that the pointer is.
    public mutating func receive(_ event: InputEvent, pointer actual: CGPoint, at time: TimeInterval) -> [Action]? {
        if case .enter(let edge, let position) = event { return enter(edge.opposite, position, actual, time) }
        guard isControlled else { return nil }
        heardTime = time
        switch event {
        case .releaseAll:
            return end(pointer: actual)
        case .move(let dx, let dy):
            let start = moved(0, 0, actual, time), now = moved(dx, dy, start, time)
            moveTime = time
            let move = Played.What.move(to: now, dx: Self.whole(now.x) - Self.whole(start.x),
                                        dy: Self.whole(now.y) - Self.whole(start.y), button: held.buttons.first)
            let back = crossing.moved(dx: dx, dy: dy, at: now, buttonHeld: !held.buttons.isEmpty)
            return declareUse(time) + [post(move)] + (back.map { [.answer(.pushedBack(position: $0))] } ?? [])
        case .button(let number, let isDown, let clickCount):
            guard number < Self.mostButtons else { return [] }
            held.note(event)
            return declareUse(time) + [post(.button(number, isDown: isDown, clickCount: clickCount, at: moved(0, 0, actual, time)))]
        case .scroll(let step):
            scroll.note(step)
            return declareUse(time) + [post(.scroll(step, at: moved(0, 0, actual, time)))]
        case .key(let usage, let isDown, let isRepeat):
            guard let key = Self.key(usage, isDown: isDown, isRepeat: isRepeat) else { return [] }
            held.note(event)
            return declareUse(time) + [post(key)]
        case .gesture(let step):
            let steps = phases.accept(step)
            guard !steps.isEmpty else { return [] }
            return declareUse(time) + play(steps, at: moved(0, 0, actual, time))
        case .alive, .enter, .played, .pushedBack, .stopped:
            return []
        }
    }

    /// Call it at least every `InputDefaults.aliveEvery` / 2 while `isControlled`.
    public mutating func tick(pointer actual: CGPoint, at time: TimeInterval) -> [Action] {
        guard isControlled else { return [] }
        if time - heardTime >= InputDefaults.silence { return end(pointer: actual) }
        if let moveTime, time - moveTime > Self.lag {
            // No later movement may come, which would show that the pointer isn't where it was put.
            _ = moved(0, 0, actual, time)
            self.moveTime = nil
        }
        // A little early rather than a whole tick late.
        guard time - aliveTime >= InputDefaults.aliveEvery * 0.9 else { return [] }
        aliveTime = time
        return [.answer(.alive)]
    }

    /// Control is over, for whatever reason. Gives everything to let go of.
    public mutating func end(pointer actual: CGPoint) -> [Action] {
        guard isControlled else { return [] }
        isControlled = false
        let place = place ?? actual
        // First, because it may move whole spaces. No desktop may stay between two.
        var actions = play(phases.cancelOpen(), at: place)
        if let step = scroll.cancel() { actions.append(post(.scroll(step, at: place))) }
        var keys = held.keys
        for event in held.releaseAll() {
            switch event {
            case .key(let usage, _, _):
                keys.remove(usage)
                guard let key = Self.key(usage, isDown: false, isRepeat: false) else { continue }
                actions.append(.post(Played(key, flags: ModifierKeys.flags(for: keys))))
            case .button(let number, _, let clickCount):
                actions.append(.post(Played(.button(number, isDown: false, clickCount: clickCount, at: place),
                                            flags: ModifierKeys.flags(for: keys))))
            default:
                break
            }
        }
        return actions
    }

    private mutating func enter(_ edge: ScreenEdge, _ position: Double?, _ actual: CGPoint, _ time: TimeInterval) -> [Action] {
        let releases = end(pointer: actual)
        isControlled = true
        heardTime = time
        aliveTime = time
        useTime = time
        moveTime = nil
        let isUpright = edge == .left || edge == .right
        let span: ClosedRange<Double> = isUpright ? main.minY ... main.maxY : main.minX ... main.maxX
        crossing = EdgeCrossing(edge: edge, screen: main, span: span)
        pointer = RemotePointer(screens: screens)
        left = [(time, actual)]
        place = pointer.move(dx: 0, dy: 0, actual: position.map(crossing.place) ?? actual)
        return releases + [.declareUse, post(.move(to: place ?? actual, dx: 0, dy: 0, button: nil))]
    }

    /// Where the pointer belongs after this movement.
    private mutating func moved(_ dx: Double, _ dy: Double, _ actual: CGPoint, _ time: TimeInterval) -> CGPoint {
        left.removeAll { time - $0.time > Self.lag }
        var start = actual
        if let place, !Self.isNear(place, actual) {
            if left.contains(where: { Self.isNear($0.place, actual) }) {
                start = place
            } else {
                drift.dx += actual.x - place.x
                drift.dy += actual.y - place.y
            }
        }
        let next = pointer.move(dx: dx, dy: dy, actual: start)
        if let place, place != next { left.append((time, place)) }
        place = next
        return next
    }

    /// As `RemotePointer` compares them.
    private static func isNear(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1 }

    private static func whole(_ value: CGFloat) -> Int { Int(value.rounded()) }

    private static func key(_ usage: UInt32, isDown: Bool, isRepeat: Bool) -> Played.What? {
        // First, because macOS shows its picture of the volume only for these.
        if let code = MediaKeys.code(forUsage: usage) { return .mediaKey(code, isDown: isDown, isRepeat: isRepeat) }
        return KeyMap.keyCode(forUsage: usage).map { .key($0, isDown: isDown, isRepeat: isRepeat) }
    }

    private func post(_ what: Played.What) -> Action {
        .post(Played(what, flags: ModifierKeys.flags(for: held.keys)))
    }

    private func play(_ steps: [GestureStep], at place: CGPoint) -> [Action] {
        let flags = ModifierKeys.flags(for: held.keys)
        return steps.map { .gesture($0, at: place, flags: flags) }
    }

    private mutating func declareUse(_ time: TimeInterval) -> [Action] {
        guard time - useTime >= Self.useEvery else { return [] }
        useTime = time
        return [.declareUse]
    }
}
