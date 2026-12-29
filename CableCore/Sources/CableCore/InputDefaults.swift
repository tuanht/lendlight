import Foundation

public enum InputDefaults {
    /// Whether the Mac shares its keyboard and trackpad until the user decides. Off until the trackpad has passed its test on
    /// both Macs.
    public static let share = false
    /// Where a movement comes from. `--input-test` shows which one has fractions of a point and adds up.
    public static let movement = MovementSource.deltas
    /// How many points the pointer has to push against the edge before it goes over to the other Mac.
    public static let push: Double = 20
    /// How often both sides say that they are still there while the Mac controls the iMac.
    public static let aliveEvery: TimeInterval = 0.1
    /// Without a word for this long, the other side counts as gone.
    public static let silence: TimeInterval = 0.4
    /// The gestures that the Mac sends. A kind gets in only after it has passed the test on both Macs: it follows the fingers
    /// and never gets stuck.
    public static let gestures: Set<GestureKind> = [.magnify, .rotate, .smartMagnify, .swipeSideways, .swipeUpDown, .spread]
    /// For a swipe that the iMac can't follow, while the Mac doesn't react to it any more: the iMac gets Control and an arrow key
    /// at its end. Only for the swipes sideways, up and down.
    public static let gesturesAsShortcuts: Set<GestureKind> = []
    /// Those of both sets above whose last event this Mac still gets, without any movement. Its Dock may take the swipe for
    /// unfinished otherwise, and then ignore this Mac's own swipes. Only for the swipes and spreading.
    public static let gesturesThatEndHere: Set<GestureKind> = []
}
