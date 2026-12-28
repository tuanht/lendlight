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

    /// What to write after `--input-test gestures`.
    public var word: String {
        switch self {
        case .magnify: "pinch"
        case .rotate: "rotation"
        case .smartMagnify: "double-tap"
        case .swipeSideways: "sideways"
        case .swipeUpDown: "up-down"
        case .spread: "spread"
        }
    }

    /// The safest first: a pinch changes a page, the last ones move the desktop.
    private static let testOrder: [GestureKind] = [.magnify, .smartMagnify, .rotate, .spread, .swipeUpDown, .swipeSideways]

    /// The kinds with these words, or all of them without any. Nil if one of the words stands for nothing.
    public static func toTest(_ words: [String]) -> [GestureKind]? {
        guard words.allSatisfy({ word in allCases.contains { $0.word == word } }) else { return nil }
        return testOrder.filter { words.isEmpty || words.contains($0.word) }
    }

    public var hasShortcut: Bool { !GestureSharing(steps: [], shortcuts: [self]).isEmpty }
}

extension InputTestLine {
    /// Before the first gesture. An older iMac app would only seem to do nothing.
    public static func trouble(iMacTakesGestures: Bool) -> InputTestLine? {
        iMacTakesGestures ? nil : InputTestLine(.fail, "Lendlight Display on the iMac is too old for gestures. Update it, then test again")
    }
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
    /// The first was cancelled because the second began.
    private var overlaps: [GestureKind: [GestureKind: Int]] = [:]
    /// By the step before this one.
    private var lastCancelled: GestureKind?
    private var unplayed = 0

    public init() {}

    public mutating func add(_ step: GestureStep, isPlayed: Bool = true) {
        if !isPlayed { unplayed += 1 }
        noteOverlap(step)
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

    /// The Mac sees both go on, and the iMac gets `cancelled` right before the other one begins.
    private mutating func noteOverlap(_ step: GestureStep) {
        let cancelled = lastCancelled
        lastCancelled = step.phase == .cancelled ? step.kind : nil
        guard step.phase == .began || step.phase == .none else { return }
        for kind in GestureKind.allCases where kind != step.kind && (kind == cancelled || counts[kind]?.stepsNow != nil) {
            overlaps[kind, default: [:]][step.kind, default: 0] += 1
            counts[kind]?.stepsNow = nil
        }
    }

    public var isEmpty: Bool { counts.isEmpty }

    /// Which other kinds cancelled this one by beginning during it, and how often.
    public func overlaps(of kind: GestureKind) -> [GestureKind: Int] { overlaps[kind] ?? [:] }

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
        } + GestureKind.allCases.flatMap { kind in
            GestureKind.allCases.compactMap { other in
                overlaps(of: kind)[other].map { InputTestLine(.note, "a \(other.name) began during a \(kind.name) and cancelled it: \($0) times") }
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

/// Counts how often control ended in the middle of a gesture. When the fingers were faster, it doesn't count.
public struct GestureCuts: Sendable {
    public let wanted: Int
    public private(set) var count = 0
    private var rounds = 0

    public init(_ wanted: Int) {
        self.wanted = wanted
    }

    /// `tally` is from the moment when control ended. Returns whether it counts.
    @discardableResult
    public mutating func add(_ tally: GestureTally, of kind: GestureKind) -> Bool {
        rounds += 1
        guard tally.isInTheMiddle(of: kind, after: 1) else { return false }
        count += 1
        return true
    }

    public var isComplete: Bool { count >= wanted }
    /// Also after twice as many rounds.
    public var isOver: Bool { isComplete || rounds >= wanted * 2 }
}

/// What the test found out about one kind. Nil is an answer that the user didn't give.
public struct GestureFinding: Equatable, Sendable {
    public enum Advice: Equatable, Sendable {
        /// It can go into `InputDefaults.gestures`.
        case steps
        /// Again after turning its sign in `GestureFields` or `GestureSigns`.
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
    /// This Mac's own gestures still work after it.
    public var ownWorks: Bool?
    /// It was tested with its last event left to this Mac, as in `InputDefaults.gesturesThatEndHere`.
    public var endsHere = false
    public var shortcutRunsOnce, isShortcutRightWay: Bool?
    private var overlaps: [GestureKind: Int] = [:]

    public init(kind: GestureKind) {
        self.kind = kind
    }

    /// Other gestures can have been the cause of what the user saw.
    public mutating func add(_ tally: GestureTally) {
        overlaps.merge(tally.overlaps(of: kind), uniquingKeysWith: +)
    }

    /// `second` is the same with the last event left to this Mac. It may have ended before anybody said whether that helps.
    public func triedAgain(_ second: GestureFinding) -> GestureFinding {
        var kept = second
        if ownWorks == false, second.ownWorks != true { kept.ownWorks = false }
        return kept
    }

    /// The iMac can't follow it well enough.
    public var hasFailed: Bool { follows == false || getsStuck == true || getsStuckAtTheEnd == true }

    /// It stays here, whatever the iMac does with it.
    private var isRuledOut: Bool { isSeen == false || macReacts == true || ownWorks == false }

    public var advice: Advice {
        guard !isRuledOut else { return .leave }
        guard isSeen == true, macReacts == false, ownWorks == true else { return .unclear }
        if hasFailed {
            guard kind.hasShortcut, shortcutRunsOnce != false else { return .leave }
            guard shortcutRunsOnce == true, let isShortcutRightWay else { return .unclear }
            return isShortcutRightWay ? .shortcut : .turnAround
        }
        guard follows == true, getsStuck == false else { return .unclear }
        // A double tap has neither a way nor a middle.
        guard kind != .smartMagnify else { return .steps }
        guard getsStuckAtTheEnd == false, let isRightWay else { return .unclear }
        return isRightWay ? .steps : .turnAround
    }

    public var line: InputTestLine {
        var text = switch advice {
        case .steps: "passed"
        case .turnAround: "goes the wrong way. Turn its sign and test it again"
        case .shortcut: "only works as a shortcut"
        case .leave: reasonToLeave + ", so it stays here"
        case .unclear: "not every question has an answer"
        }
        if endsHere, advice == .steps || advice == .shortcut { text += ", with its last event left to this Mac" }
        if !isRuledOut, hasFailed || getsStuck == nil, let (other, count) = overlaps.max(by: { $0.value < $1.value }) {
            text += ". A \(other.name) began during it and cancelled it \(count) times, which can be the cause"
        }
        return InputTestLine(advice == .steps ? .pass : advice == .unclear ? .notTested : .fail, "\(kind.name): \(text)")
    }

    private var reasonToLeave: String {
        if isSeen == false { return "the tap does not see it" }
        if macReacts == true { return "this Mac reacts itself" }
        return ownWorks == false ? "this Mac's own gestures stop working after it" : "does not work on the iMac"
    }

    /// The sets of `InputDefaults` that fit.
    public static func settings(_ findings: [GestureFinding]) -> [String] {
        func names(_ belongs: (GestureFinding) -> Bool) -> String {
            let names = findings.filter(belongs).map { "\($0.kind)" }
            return names.isEmpty ? "none" : names.joined(separator: ", ")
        }
        return ["gestures: " + names { $0.advice == .steps }, "gesturesAsShortcuts: " + names { $0.advice == .shortcut },
                "gesturesThatEndHere: " + names { $0.endsHere && [.steps, .shortcut].contains($0.advice) }]
    }
}
