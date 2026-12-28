/// Decides which Mac gets what the user does on this one's keyboard and trackpad. A key or button is released on the Mac
/// where it was pressed, and a scroll or gesture stays on the Mac where it began, so neither side sees half of one.
///
/// It has to hear of every event while controlling, and after that as long as `hasLeftOverPresses`, `hasLeftOverScroll` or
/// `hasLeftOverGesture`.
/// Call `eventsMissed()` whenever that stops.
public struct InputRouter: Sendable {
    /// Keys are USB usage codes, as in `InputEvent`.
    public enum Captured: Equatable, Sendable {
        case move
        case button(UInt8, isDown: Bool)
        case key(UInt32, isDown: Bool, isRepeat: Bool = false)
        case scroll(phase: GesturePhase, momentum: GesturePhase)
        case gesture(GestureKind, GesturePhase)
        /// macOS sends more events around a gesture than those that can be read.
        case gesturePart
        /// Control-Option-Command-K. Only its press: report the repeats and the release as a `key`, because the one that
        /// switched over may still be held.
        case switchShortcut
    }

    public enum Decision: Equatable, Sendable {
        /// macOS gets the event here.
        case toMac
        case toIMac
        /// Nobody gets it.
        case swallow
        /// The same, and control ends. The iMac gets `releaseAll`, and before it a last step with `cancelled` for each scroll or
        /// gesture that isn't over.
        case end
    }

    private enum Held: Hashable, Sendable, WithoutContent {
        case key(UInt32), button(UInt8)

        var kind: String { "held" }
    }

    private enum Place: Sendable {
        case onMac, onIMac
        /// It began on the iMac, which no longer gets it.
        case leftOver
    }

    private enum Progress: Sendable {
        case running
        /// The fingers have left the trackpad. Momentum can follow, or nothing.
        case lifted
        case over
    }

    private static let shortcutKey = Held.key(0x07000E)

    public private(set) var isControlling = false
    /// Control ended in the middle of a scroll on the iMac, which gets a last step with `cancelled` then. Stays until the
    /// next `begin`. False once the fingers were lifted and no momentum had begun, because the iMac has seen the end.
    public private(set) var endedDuringScroll = false
    /// Keys or buttons pressed for the iMac are still down after control ended, and their release must not reach this Mac.
    public var hasLeftOverPresses: Bool { !isControlling && !leftOver.isEmpty }
    /// The rest of a scroll on the iMac may still come after control ended. Nothing tells when a scroll without momentum
    /// is over, so this can stay true until the next one. Wait for it only for a limited time.
    public var hasLeftOverScroll: Bool { scroll == .leftOver }
    /// The same for a gesture. Its end can be missed too.
    public var hasLeftOverGesture: Bool { !isControlling && gestures.values.contains(.leftOver) }

    /// Pressed on this Mac before control began.
    private var heldOnMac: Set<Held> = []
    private var heldOnIMac: Set<Held> = []
    /// Pressed while controlling, and already released on the iMac. This Mac never saw the press.
    private var leftOver: Set<Held> = []
    private var scroll = Place.onMac
    private var progress = Progress.over
    /// Those that go on.
    private var gestures: [GestureKind: Place] = [:]
    private var sharedGestures: Set<GestureKind> = []

    public init() {}

    /// Control begins. `held` and `buttons` are down at this moment. This Mac keeps all gestures but `gestures`. Does nothing
    /// while already controlling.
    public mutating func begin(held: Set<UInt32>, buttons: Set<UInt8>, gestures: Set<GestureKind> = []) {
        guard !isControlling else { return }
        sharedGestures = gestures
        isControlling = true
        endedDuringScroll = false
        let down = Set(held.map(Held.key)).union(buttons.map(Held.button))
        // The release of anything else was missed.
        leftOver.formIntersection(down)
        heldOnMac = down.subtracting(leftOver)
    }

    public mutating func handle(_ event: Captured) -> Decision {
        switch event {
        case .switchShortcut:
            return switchBack()
        case .move:
            return isControlling ? .toIMac : .toMac
        case .button(let number, let isDown):
            return isDown ? pressed(.button(number)) : released(.button(number))
        case .key(let usage, let isDown, let isRepeat):
            guard isDown else { return released(.key(usage)) }
            return isRepeat ? repeated(.key(usage)) : pressed(.key(usage))
        case .scroll(let phase, let momentum):
            return scrolled(phase, momentum)
        case .gesture(let kind, let phase):
            return gestured(kind, phase)
        case .gesturePart:
            return gestures.values.contains { $0 != .onMac } ? .swallow : .toMac
        }
    }

    /// The iMac is gone, or its user ended control.
    public mutating func lost() {
        guard isControlling else { return }
        isControlling = false
        leftOver.formUnion(heldOnIMac)
        heldOnIMac = []
        heldOnMac = []
        if scroll == .onIMac {
            endedDuringScroll = progress == .running
            scroll = progress == .over ? .onMac : .leftOver
        }
        gestures = gestures.mapValues { $0 == .onIMac ? .leftOver : $0 }
    }

    /// The tap has stopped, so releases may go unseen. Also ends control. Everything from before is forgotten, or the next
    /// release of the same key would be kept from this Mac.
    public mutating func eventsMissed() {
        lost()
        leftOver = []
        scroll = .onMac
        progress = .over
        gestures = [:]
    }

    private mutating func switchBack() -> Decision {
        guard isControlling else { return pressed(Self.shortcutKey) }
        let sawPress = heldOnMac.contains(Self.shortcutKey)
        lost()
        if !sawPress { leftOver.insert(Self.shortcutKey) }
        return .end
    }

    // MARK: Keys and buttons

    private mutating func pressed(_ one: Held) -> Decision {
        // The release of an earlier press was missed.
        heldOnMac.remove(one)
        leftOver.remove(one)
        guard isControlling else { return .toMac }
        heldOnIMac.insert(one)
        return .toIMac
    }

    private func repeated(_ one: Held) -> Decision {
        if heldOnIMac.contains(one) { return .toIMac }
        // This Mac gets no key while it controls the iMac, and the iMac wouldn't get the release of a press from here.
        return isControlling || leftOver.contains(one) ? .swallow : .toMac
    }

    private mutating func released(_ one: Held) -> Decision {
        if leftOver.remove(one) != nil { return .swallow }
        if heldOnIMac.remove(one) != nil { return .toIMac }
        // Also when its press was missed: a release too many does no harm here, a missing one does.
        heldOnMac.remove(one)
        return .toMac
    }

    // MARK: Scrolling

    private mutating func scrolled(_ phase: GesturePhase, _ momentum: GesturePhase) -> Decision {
        // The step of a mouse wheel stands alone.
        if phase == .none, momentum == .none { return isControlling ? .toIMac : .toMac }
        if phase == .mayBegin || phase == .began { scroll = isControlling ? .onIMac : .onMac }
        progress = if phase == .cancelled || momentum == .ended || momentum == .cancelled { .over }
            else if phase == .ended { .lifted }
            else { .running }
        switch scroll {
        case .onMac: return .toMac
        case .onIMac: return .toIMac
        case .leftOver:
            if progress == .over { scroll = .onMac }
            return .swallow
        }
    }

    // MARK: Gestures

    private mutating func gestured(_ kind: GestureKind, _ phase: GesturePhase) -> Decision {
        let next: Place = isControlling && sharedGestures.contains(kind) ? .onIMac : .onMac
        switch phase {
        // A double tap stands alone.
        case .none: return next == .onIMac ? .toIMac : .toMac
        case .mayBegin, .began: gestures[kind] = next
        case .changed, .ended, .cancelled: break
        }
        // The beginning of one that isn't known was before the tap.
        let place = gestures[kind] ?? .onMac
        if phase == .ended || phase == .cancelled { gestures[kind] = nil }
        switch place {
        case .onMac: return .toMac
        case .onIMac: return .toIMac
        case .leftOver: return .swallow
        }
    }
}

extension InputRouter.Captured: WithoutContent {
    var kind: String {
        switch self {
        case .move: "move"
        case .button: "button"
        case .key: "key"
        case .scroll: "scroll"
        case .gesture: "gesture"
        case .gesturePart: "gesturePart"
        case .switchShortcut: "switchShortcut"
        }
    }
}
