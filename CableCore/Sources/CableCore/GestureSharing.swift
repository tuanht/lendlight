/// Which gestures the Mac catches while it controls the iMac, and how they get there. It keeps all others and reacts itself.
public struct GestureSharing: Equatable, Sendable {
    public enum Way: Equatable, Sendable {
        /// The iMac plays each step.
        case steps
        /// The iMac gets the keys that do the same, once at the end.
        case shortcut
    }

    /// Those with a shortcut in macOS.
    private static let withShortcut: Set<GestureKind> = [.swipeSideways, .swipeUpDown]

    public static let standard = GestureSharing(steps: InputDefaults.gestures, shortcuts: InputDefaults.gesturesAsShortcuts,
                                                endsHere: InputDefaults.gesturesThatEndHere)

    private let steps, shortcuts, endsHere: Set<GestureKind>

    /// `steps` comes first for a kind that is in both.
    public init(steps: Set<GestureKind>, shortcuts: Set<GestureKind> = [], endsHere: Set<GestureKind> = []) {
        self.steps = steps
        self.shortcuts = shortcuts.intersection(Self.withShortcut)
        self.endsHere = endsHere
    }

    /// For an iMac that doesn't know gestures. It does know keys.
    public var withoutSteps: GestureSharing { GestureSharing(steps: [], shortcuts: shortcuts, endsHere: endsHere) }

    public var isEmpty: Bool { kinds.isEmpty }
    public var kinds: Set<GestureKind> { steps.union(shortcuts) }

    /// Whether this Mac gets this event although the iMac has the gesture. It has to lose its movement first.
    public func endsHere(_ kind: GestureKind, _ phase: GesturePhase) -> Bool {
        phase == .ended && kind.isForDock && endsHere.contains(kind)
    }

    /// Nil when the Mac keeps it.
    public func way(of kind: GestureKind) -> Way? {
        steps.contains(kind) ? .steps : shortcuts.contains(kind) ? .shortcut : nil
    }
}
