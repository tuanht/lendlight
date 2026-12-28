/// Runs on the iMac, and lets only whole gestures through. A swipe left halfway would keep the desktop between two spaces.
public struct GesturePhases: Sendable {
    /// Has begun and not ended.
    private var open: GestureStep?

    public var openKind: GestureKind? { open?.kind }

    public init() {}

    /// Gives the steps to play, in order.
    public mutating func accept(_ step: GestureStep) -> [GestureStep] {
        if step.kind == .smartMagnify {
            // Complete in itself, so it opens nothing.
            return step.phase == .none ? cancelOpen() + [step] : []
        }
        switch step.phase {
        case .began:
            let cancelled = cancelOpen()
            open = step
            return cancelled + [step]
        case .changed:
            guard step.kind == openKind else { return [] }
            open = step
            return [step]
        case .ended, .cancelled:
            guard step.kind == openKind else { return [] }
            open = nil
            return [step]
        case .none, .mayBegin:
            return []
        }
    }

    /// Call it on `releaseAll` and when the input is lost.
    ///
    /// A swipe is cancelled where it was, because its amount is the whole way, and 0 could make the desktop jump before it
    /// settles. A pinch or rotation gets 0, which adds nothing.
    public mutating func cancelOpen() -> [GestureStep] {
        guard let last = open else { return [] }
        open = nil
        return [GestureStep(kind: last.kind, phase: .cancelled, amount: last.kind.amountIsProgress ? last.amount : 0,
                            velocityX: 0, velocityY: 0)]
    }
}
