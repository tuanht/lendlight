/// Decides which Mac gets what the user does on this one's keyboard and trackpad. A key or button is released on the Mac
/// where it was pressed, and a scroll stays on the Mac where it began, so neither side sees half of one.
///
/// After control ended, go on reporting events until everything held is released and the scroll is over.
public struct InputRouter: Sendable {
    /// Keys are USB usage codes, as in `InputEvent`.
    public enum Captured: Equatable, Sendable {
        case move
        case button(UInt8, isDown: Bool)
        case key(UInt32, isDown: Bool)
        case scroll(phase: GesturePhase, momentum: GesturePhase)
        /// Control-Option-Command-K. Report only its press, not the repeats, because the one that switched over may still
        /// be held.
        case switchShortcut
    }

    public enum Decision: Equatable, Sendable {
        /// macOS gets the event here.
        case toMac
        case toIMac
        /// Nobody gets it.
        case swallow
        /// The same, and control ends. The iMac gets `releaseAll`, and `cancelled` for a scroll that isn't over.
        case end
    }

    private enum Held: Hashable, Sendable {
        case key(UInt32), button(UInt8)
    }

    private enum Scroll: Sendable {
        case onMac, onIMac
        /// It began on the iMac, which no longer gets it.
        case leftOver
    }

    private static let shortcutKey = Held.key(0x07000E)

    public private(set) var isControlling = false

    /// Pressed on this Mac before control began.
    private var heldOnMac: Set<Held> = []
    private var heldOnIMac: Set<Held> = []
    /// Pressed while controlling, and already released on the iMac. This Mac never saw the press.
    private var leftOver: Set<Held> = []
    private var scroll = Scroll.onMac
    private var isScrollOver = true

    public init() {}

    /// Control begins. `held` and `buttons` are down at this moment. Does nothing while already controlling.
    public mutating func begin(held: Set<UInt32>, buttons: Set<UInt8>) {
        guard !isControlling else { return }
        isControlling = true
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
            // Buttons don't repeat, so this is a new press.
            if isDown { forget(.button(number)) }
            return isDown ? pressed(.button(number)) : released(.button(number))
        case .key(let usage, let isDown):
            return isDown ? pressed(.key(usage)) : released(.key(usage))
        case .scroll(let phase, let momentum):
            return scrolled(phase, momentum)
        }
    }

    /// The iMac is gone, or its user ended control.
    public mutating func lost() {
        guard isControlling else { return }
        isControlling = false
        leftOver.formUnion(heldOnIMac)
        heldOnIMac = []
        heldOnMac = []
        scroll = scroll == .onMac || isScrollOver && scroll == .onIMac ? .onMac : .leftOver
    }

    private mutating func switchBack() -> Decision {
        guard isControlling else { return leftOver.contains(Self.shortcutKey) ? .swallow : .toMac }
        let sawPress = heldOnMac.contains(Self.shortcutKey)
        lost()
        if !sawPress { leftOver.insert(Self.shortcutKey) }
        return .end
    }

    // MARK: Keys and buttons

    private mutating func forget(_ one: Held) {
        heldOnMac.remove(one)
        leftOver.remove(one)
    }

    private mutating func pressed(_ one: Held) -> Decision {
        // A key that repeats. This Mac gets no key while it controls the iMac, and the iMac wouldn't get the release.
        if leftOver.contains(one) || heldOnMac.contains(one) { return .swallow }
        guard isControlling else { return .toMac }
        heldOnIMac.insert(one)
        return .toIMac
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
        isScrollOver = phase == .cancelled || momentum == .ended || momentum == .cancelled
        switch scroll {
        case .onMac: return .toMac
        case .onIMac: return .toIMac
        case .leftOver:
            if isScrollOver { scroll = .onMac }
            return .swallow
        }
    }
}
