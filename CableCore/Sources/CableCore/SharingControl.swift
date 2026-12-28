import Foundation

/// Decides when this Mac begins and ends to control the iMac. The app reports what happens and carries out the commands.
/// All times are in seconds, on a clock that never goes back.
public struct SharingControl: Sendable {
    public enum Command: Equatable, Sendable { case begin, end, connectDisplay }

    /// One press can arrive by the menu, the global shortcut and the tap. A second one this soon is the same.
    private static let onePress: TimeInterval = 0.3

    /// Without one, nobody can see this Mac's own desktop. So the iMac is controlled all the time that its display is off,
    /// and the way back is to connect the display.
    public var hasOtherScreen = true
    /// This Mac is locked or asleep, or another user has it.
    public var isScreenOff = false
    public private(set) var isControlling = false

    private var isReady = false
    /// Without another screen, control begins without the user.
    private var beginsAlone = false
    /// macOS turned the tap off, so only the user may try again.
    private var wasTapStopped = false
    private var pressTime = -TimeInterval.infinity

    public init() {}

    /// Control can begin, or not any more.
    public mutating func became(isReady: Bool) {
        if isReady, !self.isReady { beginsAlone = !wasTapStopped }
        self.isReady = isReady
    }

    /// Control-Option-Command-K, from wherever it was seen.
    public mutating func shortcutPressed(at time: TimeInterval) -> Command? {
        guard isReady || isControlling, isNewPress(at: time) else { return nil }
        guard hasOtherScreen else { return connectDisplay() }
        return isControlling ? .end : begin()
    }

    /// The menu.
    public mutating func start(at time: TimeInterval) -> Command? {
        guard !isControlling, isReady, isNewPress(at: time) else { return nil }
        return begin()
    }

    /// Call it when anything changed, and about once a second.
    public func look() -> Command? {
        !hasOtherScreen && isReady && beginsAlone && !isControlling && !isScreenOff ? .begin : nil
    }

    public mutating func began(at time: TimeInterval) {
        isControlling = true
        wasTapStopped = false
        pressTime = time
    }

    public mutating func ended(_ reason: InputControl.End, at time: TimeInterval) -> Command? {
        isControlling = false
        switch reason {
        case .shortcut:
            pressTime = time
            return hasOtherScreen ? nil : connectDisplay()
        case .tapStopped:
            wasTapStopped = true
            beginsAlone = false
        default:
            break
        }
        return nil
    }

    private func begin() -> Command? { isScreenOff ? nil : .begin }

    private mutating func connectDisplay() -> Command {
        beginsAlone = false
        return .connectDisplay
    }

    private mutating func isNewPress(at time: TimeInterval) -> Bool {
        guard time - pressTime >= Self.onePress else { return false }
        pressTime = time
        return true
    }
}

/// While a password is typed on this Mac, macOS hides all keys from a tap. Then they would go into that field, and the
/// shortcut wouldn't end control. Look when control begins, and every half second after that.
public struct SecureInputCheck: Sendable {
    public enum Step: Equatable, Sendable {
        /// Bring the panel to the front, which takes the focus from the field.
        case takeFocus
        /// It didn't help, so tell the user.
        case showProblem
        case hideProblem
    }

    private enum State: Sendable { case off, tookFocus, blocked }
    private var state = State.off

    public init() {}

    public mutating func look(isOn: Bool) -> Step? {
        switch (state, isOn) {
        case (.off, true):
            state = .tookFocus
            return .takeFocus
        case (.tookFocus, true):
            state = .blocked
            return .showProblem
        case (.blocked, false):
            state = .off
            return .hideProblem
        case (_, false):
            state = .off
            return nil
        case (.blocked, true):
            return nil
        }
    }
}
