import Foundation

/// What a gesture event of macOS holds. Apple describes neither these events nor their fields, so a later version can change
/// them, and whatever isn't known here gives nil.
///
/// The numbers come from these places. No code was taken over.
/// - Documented: the phases are those of `CGGesturePhase`. The kinds are the numbers of Apple's HID event types, in
///   IOHIDFamily (apple-oss-distributions, 777ccd96), where a swipe's progress is "fraction (1.0 = 100%)".
/// - Seen on macOS 27.0.1 by asking AppKit about events made in memory: the kinds of type 29, with the value in field 113 and
///   the phase in 132. That earlier versions have the same is GlassPad's word (Tsang, MIT, 49536238), which posts pinches.
/// - Read in GlassPad and in InstantSpaceSwitcher (jurplel, MIT, 2b883a99): type 30 with the kind in field 110, the motion in 123,
///   the progress in 124, the velocity in 129 and 130, and the phase in 132. A posted swipe to the right is positive.
/// - Seen with `--input-test gestures`, a MacBook on macOS 27 and an iMac on macOS 15.8.3: a swipe sideways has the same sign on
///   both, and up, down and spread the opposite one.
/// - Guessed: that positive is up and apart on the MacBook. Only the arrow keys of `gesturesAsShortcuts` depend on it.
public struct GestureFields: Equatable, Sendable {
    /// The event that macOS 27 attaches to a swipe. Its fields can be empty then.
    public struct Attached: Equatable, Sendable {
        public var type, phase, motion: Int64
        public var progress, velocityX, velocityY: Double

        public init(type: Int64, phase: Int64, motion: Int64, progress: Double, velocityX: Double, velocityY: Double) {
            self.type = type
            self.phase = phase
            self.motion = motion
            self.progress = progress
            self.velocityX = velocityX
            self.velocityY = velocityY
        }
    }

    /// Two fingers: pinch, rotation and double tap.
    public static let gesture: UInt32 = 29
    /// The Dock moves the spaces and Mission Control with it.
    public static let dockSwipe: UInt32 = 30

    private enum Kind {
        static let rotation: Int64 = 5, scale: Int64 = 8, zoomToggle: Int64 = 22, dockSwipe: Int64 = 23
    }

    private enum Motion {
        static let sideways: Int64 = 1, upDown: Int64 = 2, spread: Int64 = 3
    }

    public var type: UInt32
    /// Field 110.
    public var kind: Int64
    /// Field 132.
    public var phase: Int64
    /// Field 123.
    public var motion: Int64
    /// Field 113. What this one event adds to the pinch or rotation, which is in degrees.
    public var value: Double
    /// Field 124. How far a swipe has come since it began.
    public var progress: Double
    /// Fields 129 and 130.
    public var velocityX, velocityY: Double
    public var attached: Attached?

    public init(type: UInt32, kind: Int64 = 0, phase: Int64 = 0, motion: Int64 = 0, value: Double = 0, progress: Double = 0,
                velocityX: Double = 0, velocityY: Double = 0, attached: Attached? = nil) {
        self.type = type
        self.kind = kind
        self.phase = phase
        self.motion = motion
        self.value = value
        self.progress = progress
        self.velocityX = velocityX
        self.velocityY = velocityY
        self.attached = attached
    }

    /// Nil when it is no gesture, or none that is known here.
    public func step(_ signs: GestureSigns) -> GestureStep? {
        switch type {
        case Self.gesture:
            switch kind {
            // Complete in itself, whatever phase macOS puts on it.
            case Kind.zoomToggle: GestureStep(kind: .smartMagnify, phase: .none, amount: 0, velocityX: 0, velocityY: 0)
            case Kind.scale: Self.step(.magnify, phase, value)
            case Kind.rotation: Self.step(.rotate, phase, value)
            default: nil
            }
        case Self.dockSwipe:
            if kind == Kind.dockSwipe {
                Self.swipe(motion, phase, progress, velocityX, velocityY, sideways: signs.sideways)
            } else if kind == 0, let attached, attached.type == Kind.dockSwipe {
                Self.swipe(attached.motion, attached.phase, attached.progress, attached.velocityX, attached.velocityY,
                           sideways: signs.attachedSideways)
            } else {
                nil
            }
        default:
            nil
        }
    }

    /// For the iMac, whose macOS is older than 26. Nil for a step that no event stands for.
    public init?(_ step: GestureStep) {
        guard [step.amount, step.velocityX, step.velocityY].allSatisfy(\.isFinite) else { return nil }
        guard step.kind != .smartMagnify else {
            guard step.phase == .none else { return nil }
            self.init(type: Self.gesture, kind: Kind.zoomToggle)
            return
        }
        let phase: Int64
        switch step.phase {
        case .began: phase = 1
        case .changed: phase = 2
        case .ended: phase = 4
        case .cancelled: phase = 8
        case .none, .mayBegin: return nil
        }
        func swipe(_ motion: Int64, _ sign: Double = 1) -> GestureFields {
            GestureFields(type: Self.dockSwipe, kind: Kind.dockSwipe, phase: phase, motion: motion, progress: step.amount * sign,
                          velocityX: step.velocityX * sign, velocityY: step.velocityY * sign)
        }
        self = switch step.kind {
        case .magnify, .smartMagnify: GestureFields(type: Self.gesture, kind: Kind.scale, phase: phase, value: step.amount)
        case .rotate: GestureFields(type: Self.gesture, kind: Kind.rotation, phase: phase, value: step.amount)
        case .swipeSideways: swipe(Motion.sideways)
        case .swipeUpDown: swipe(Motion.upDown, -1)
        case .spread: swipe(Motion.spread, -1)
        }
    }

    private static func swipe(_ motion: Int64, _ phase: Int64, _ progress: Double, _ x: Double, _ y: Double,
                              sideways: Double) -> GestureStep? {
        switch motion {
        case Motion.sideways: step(.swipeSideways, phase, progress * sideways, x * sideways, y)
        case Motion.upDown: step(.swipeUpDown, phase, progress, x, y)
        case Motion.spread: step(.spread, phase, progress, x, y)
        default: nil
        }
    }

    private static func step(_ kind: GestureKind, _ phase: Int64, _ amount: Double, _ x: Double = 0, _ y: Double = 0) -> GestureStep? {
        let known: GesturePhase
        switch phase {
        case 1: known = .began
        case 2: known = .changed
        case 4: known = .ended
        case 8: known = .cancelled
        case 128: known = .mayBegin
        default: return nil
        }
        guard amount.isFinite, x.isFinite, y.isFinite else { return nil }
        // The iMac would close the connection at more.
        func sendable(_ value: Double) -> Double { min(max(value, -InputPacket.farthest), InputPacket.farthest) }
        return GestureStep(kind: kind, phase: known, amount: sendable(amount), velocityX: sendable(x), velocityY: sendable(y))
    }
}

/// Which sign a swipe to the space on the right has in the events of this Mac. The amount of a `GestureStep` is positive for it.
public struct GestureSigns: Equatable, Sendable {
    /// In the fields. The projects named in `GestureFields` agree on macOS 26. For 27, InstantSpaceSwitcher finds the same, and
    /// iss (joshuarli, 13d5dfbb) the opposite. For 25 and before, it is only iss.
    public let sideways: Double
    /// In the attached event. By InstantSpaceSwitcher, it follows "Natural scrolling".
    public let attachedSideways: Double

    public init(macOS version: Int, isScrollingNatural: Bool) {
        sideways = version < 26 ? -1 : 1
        attachedSideways = isScrollingNatural ? -1 : 1
    }
}
