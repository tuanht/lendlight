/// Runs on the iMac, and lets only whole gestures through. A swipe left halfway would keep the desktop between two spaces.
public struct GesturePhases: Sendable {
    /// Has begun and not ended.
    private var open: GestureKind?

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
            open = step.kind
            return cancelled + [step]
        case .changed:
            return step.kind == open ? [step] : []
        case .ended, .cancelled:
            guard step.kind == open else { return [] }
            open = nil
            return [step]
        case .none, .mayBegin:
            return []
        }
    }

    /// Call it on `releaseAll` and when the input is lost.
    ///
    /// The step it makes carries 0 for the amount and both velocities. To be checked on both Macs in step 3 of Task 13, for
    /// a swipe and for a pinch.
    public mutating func cancelOpen() -> [GestureStep] {
        guard let kind = open else { return [] }
        open = nil
        return [GestureStep(kind: kind, phase: .cancelled, amount: 0, velocityX: 0, velocityY: 0)]
    }
}
