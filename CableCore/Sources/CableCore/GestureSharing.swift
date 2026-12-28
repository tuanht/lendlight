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

    public static let standard = GestureSharing(steps: InputDefaults.gestures, shortcuts: InputDefaults.gesturesAsShortcuts)

    private let steps, shortcuts: Set<GestureKind>

    /// `steps` comes first for a kind that is in both.
    public init(steps: Set<GestureKind>, shortcuts: Set<GestureKind> = []) {
        self.steps = steps
        self.shortcuts = shortcuts.intersection(Self.withShortcut)
    }

    /// For an iMac that doesn't know gestures. It does know keys.
    public var withoutSteps: GestureSharing { GestureSharing(steps: [], shortcuts: shortcuts) }

    public var isEmpty: Bool { kinds.isEmpty }
    public var kinds: Set<GestureKind> { steps.union(shortcuts) }

    /// Nil when the Mac keeps it.
    public func way(of kind: GestureKind) -> Way? {
        steps.contains(kind) ? .steps : shortcuts.contains(kind) ? .shortcut : nil
    }
}
