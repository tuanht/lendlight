import Foundation

extension GestureKind {
    /// For the log and the instructions of the test.
    public var name: String {
        switch self {
        case .magnify: "pinch"
        case .rotate: "rotation"
        case .smartMagnify: "double tap with two fingers"
        case .swipeSideways: "swipe sideways"
        case .swipeUpDown: "swipe up or down"
        case .spread: "spread or pinch with thumb and three fingers"
        }
    }

    public var hasShortcut: Bool { !GestureSharing(steps: [], shortcuts: [self]).isEmpty }
}

/// Counts gestures on one Mac, from the beginning to the end of one time of control.
public struct GestureTally: Sendable {
    private struct Count {
        var begun = 0, steps = 0, ended = 0, cancelled = 0, taps = 0
        /// Since the last beginning. Nil after the end.
        var stepsNow: Int?
        var least = 0.0, most = 0.0
    }

    private var counts: [GestureKind: Count] = [:]
    private var unplayed = 0

    public init() {}

    public mutating func add(_ step: GestureStep, isPlayed: Bool = true) {
        if !isPlayed { unplayed += 1 }
        var count = counts[step.kind] ?? Count()
        switch step.phase {
        case .none: count.taps += 1
        case .mayBegin: break
        case .began:
            count.begun += 1
            count.stepsNow = 0
        case .changed:
            count.steps += 1
            count.stepsNow = count.stepsNow.map { $0 + 1 }
        case .ended, .cancelled:
            if step.phase == .ended { count.ended += 1 } else { count.cancelled += 1 }
            count.stepsNow = nil
        }
        count.least = min(count.least, step.amount)
        count.most = max(count.most, step.amount)
        counts[step.kind] = count
    }

    public var isEmpty: Bool { counts.isEmpty }

    /// How many of them are over.
    public func tries(of kind: GestureKind) -> Int { counts[kind].map { $0.ended + $0.cancelled + $0.taps } ?? 0 }

    /// One goes on, and has had at least so many steps.
    public func isInTheMiddle(of kind: GestureKind, after steps: Int) -> Bool { counts[kind]?.stepsNow.map { $0 >= steps } ?? false }

    /// What was counted.
    public var notes: [InputTestLine] {
        GestureKind.allCases.compactMap { kind in
            counts[kind].map { count in
                InputTestLine(.note, kind == .smartMagnify ? "\(kind.name): \(count.taps)"
                    : "\(kind.name): \(count.begun) begun, \(count.steps) steps, \(count.ended) ended, \(count.cancelled) cancelled, "
                        + String(format: "amounts from %.3f to %.3f", count.least, count.most))
            }
        }
    }

    /// For the iMac, after control has ended.
    public var lines: [InputTestLine] {
        guard !counts.isEmpty else { return [InputTestLine(.note, "no gesture arrived")] }
        let open = GestureKind.allCases.filter { kind in counts[kind].map { $0.begun != $0.ended + $0.cancelled } ?? false }
        let fails = open.map { InputTestLine(.fail, "a \($0.name) has no end") }
            + (unplayed > 0 ? [InputTestLine(.fail, "\(unplayed) steps could not be played")] : [])
        return notes + (fails.isEmpty ? [InputTestLine(.pass, "every gesture was brought to an end, and every step was played")] : fails)
    }
}

/// What the test found out about one kind. Nil is an answer that the user didn't give.
public struct GestureFinding: Equatable, Sendable {
    public enum Advice: Equatable, Sendable {
        /// It can go into `InputDefaults.gestures`.
        case steps
        /// The same after turning its sign in `GestureFields`.
        case turnAround
        /// It can go into `InputDefaults.gesturesAsShortcuts`.
        case shortcut
        /// This Mac keeps it.
        case leave
        case unclear
    }

    public let kind: GestureKind
    /// The tap saw it, and it could be read.
    public var isSeen: Bool?
    /// This Mac did something itself, although the tap kept the events from it.
    public var macReacts: Bool?
    public var follows, isRightWay: Bool?
    /// In many tries, and when control ended in the middle of one.
    public var getsStuck, getsStuckAtTheEnd: Bool?
    public var shortcutWorks: Bool?

    public init(kind: GestureKind) {
        self.kind = kind
    }

    public var advice: Advice {
        guard isSeen != false, macReacts != true else { return .leave }
        guard isSeen == true, macReacts == false else { return .unclear }
        if follows == false || getsStuck == true || getsStuckAtTheEnd == true {
            guard kind.hasShortcut, let shortcutWorks else { return kind.hasShortcut ? .unclear : .leave }
            return shortcutWorks ? .shortcut : .leave
        }
        guard follows == true, getsStuck == false else { return .unclear }
        // A double tap has neither a way nor a middle.
        guard kind != .smartMagnify else { return .steps }
        guard getsStuckAtTheEnd == false, let isRightWay else { return .unclear }
        return isRightWay ? .steps : .turnAround
    }

    public var line: InputTestLine {
        let text = switch advice {
        case .steps: "passed"
        case .turnAround: "goes the wrong way, but passed otherwise. Turn its sign and test it again"
        case .shortcut: "only works as a shortcut"
        case .leave: isSeen == true ? (macReacts == true ? "this Mac reacts itself, so it stays here" : "does not work on the iMac, so it stays here")
            : "the tap does not see it, so it stays here"
        case .unclear: "not every question has an answer"
        }
        return InputTestLine(advice == .steps ? .pass : advice == .unclear ? .notTested : .fail, "\(kind.name): \(text)")
    }

    /// The two sets of `InputDefaults` that fit.
    public static func settings(_ findings: [GestureFinding]) -> [String] {
        func names(_ advice: Advice) -> String {
            let names = findings.filter { $0.advice == advice }.map { "\($0.kind)" }
            return names.isEmpty ? "none" : names.joined(separator: ", ")
        }
        return ["gestures: \(names(.steps))", "gesturesAsShortcuts: \(names(.shortcut))"]
    }
}
