/// Remembers whether a scroll is still going on, so that it can be ended properly when control ends in the middle of it.
public struct RunningScroll: Sendable {
    private var last: ScrollStep?

    public init() {}

    public mutating func note(_ step: ScrollStep) {
        let isRunning = switch (step.phase, step.momentum) {
        // One of a mouse wheel stands alone.
        case (.none, .none), (.ended, _), (.cancelled, _), (_, .ended), (_, .cancelled): false
        default: true
        }
        last = isRunning ? step : nil
    }

    /// The step that ends it, or nil when nothing goes on. Forgets the scroll.
    public mutating func cancel() -> ScrollStep? {
        defer { last = nil }
        return last.map {
            ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: 0, fixedX: 0, fixedY: 0, isContinuous: $0.isContinuous,
                       phase: $0.momentum == .none ? .cancelled : .none, momentum: $0.momentum == .none ? .none : .cancelled)
        }
    }
}
