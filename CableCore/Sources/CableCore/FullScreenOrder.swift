import Foundation

/// Decides when the picture's window enters and leaves full screen. macOS takes about a second for either, and loses its
/// way when the next one starts meanwhile. So there is only one at a time, and afterwards the last wish counts.
/// All times are in seconds, on a clock that never goes back.
public struct FullScreenOrder: Sendable {
    public enum Event: Equatable, Sendable {
        /// The picture starts, or ends.
        case show, hide
        /// macOS is done, or couldn't enter.
        case entered, failed
        /// The window begins to leave full screen, and has left it.
        case leaving, left
        /// Report it a few times a second while `isWaiting`, with what macOS says about the window.
        case tick(isFullScreen: Bool)
    }

    public enum Action: Equatable, Sendable {
        /// Open a window and enter full screen with it.
        case enter
        /// Full screen doesn't work, so open a window that covers the desktop.
        case cover
        /// Close the window. In full screen, its space goes with it.
        case close
        /// The user left full screen by hand, which means the same as hiding the picture.
        case tellMac
    }

    private enum State { case off, entering, full, covering, leaving }

    private static let mostTries = 3
    /// Between two transitions, because macOS still moves to the desktop when it reports the end of one.
    private static let pause: TimeInterval = 1
    /// After that, the answer of macOS is missing.
    private static let patience: TimeInterval = 5

    private var state = State.off
    private var isWanted = false
    private var failures = 0
    private var since: TimeInterval = 0
    private var earliest = -TimeInterval.infinity

    public init() {}

    /// The picture is wanted, or its window isn't gone yet.
    public var isInUse: Bool { isWanted || state != .off }

    /// Something is due that only `tick` brings.
    public var isWaiting: Bool {
        switch state {
        case .off: return isWanted
        case .entering, .leaving: return true
        case .full, .covering: return false
        }
    }

    /// `canMove` is false while nobody could see a transition, because the iMac is locked or its screen sleeps. macOS may
    /// then not finish it.
    public mutating func handle(_ event: Event, canMove: Bool, at time: TimeInterval) -> Action? {
        switch event {
        case .show:
            if !isWanted { failures = 0 }
            isWanted = true
        case .hide:
            isWanted = false
        case .entered:
            if state == .entering { state = .full }
        case .failed:
            if state == .entering { return fail(at: time) }
        case .leaving:
            guard state == .full || state == .entering else { break }
            isWanted = false
            change(to: .leaving, at: time)
            return .tellMac
        case .left:
            if state == .leaving { rest(at: time) }
        case .tick(let isFullScreen):
            if state == .entering, !canMove { since = time }
            guard isWaiting, state != .off, time - since >= Self.patience else { break }
            if state == .leaving {
                rest(at: time)
            } else if isFullScreen {
                state = .full
            } else {
                return fail(at: time)
            }
        }
        return next(canMove: canMove, at: time)
    }

    private mutating func next(canMove: Bool, at time: TimeInterval) -> Action? {
        switch state {
        case .off where isWanted && canMove && time >= earliest:
            change(to: failures < Self.mostTries ? .entering : .covering, at: time)
            return state == .entering ? .enter : .cover
        case .full where !isWanted:
            change(to: .leaving, at: time)
            return .close
        case .covering where !isWanted:
            rest(at: time)
            return .close
        default:
            return nil
        }
    }

    private mutating func change(to state: State, at time: TimeInterval) {
        self.state = state
        since = time
    }

    private mutating func rest(at time: TimeInterval) {
        state = .off
        earliest = time + Self.pause
    }

    private mutating func fail(at time: TimeInterval) -> Action {
        failures += 1
        rest(at: time)
        return .close
    }
}
