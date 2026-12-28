import Foundation

/// Decides when this Mac begins and ends to control the iMac. The app reports what happens and carries out the commands.
/// All times are in seconds, on a clock that never goes back.
public struct SharingControl: Sendable {
    public enum Command: Equatable, Sendable { case begin, end, connectDisplay }

    /// One press can arrive by the menu, the global shortcut and the tap. A second one this soon is the same.
    private static let onePress: TimeInterval = 0.3

    /// A monitor can be gone for a moment, when it sleeps or is switched to another computer. The built-in screen goes some time
    /// before macOS says that the screens sleep, and may come some time after it says that they are awake.
    private static let patience: TimeInterval = 3

    public private(set) var isControlling = false
    /// No other screen for some time, so nobody can see this Mac's own desktop. The iMac is controlled all the time that its
    /// display is off then, and the way back is to connect the display.
    public private(set) var isAlone = false

    /// This Mac is locked or asleep, or another user has it.
    private var isScreenOff = false
    private var isReady = false
    /// While alone, control may begin without the user.
    private var beginsAlone = false
    /// It did.
    private var beganAlone = false
    /// macOS turned the tap off, so only the user may try again.
    private var wasTapStopped = false
    private var pressTime = -TimeInterval.infinity
    /// Since when there is no other screen.
    private var goneTime: TimeInterval?
    /// The last time when a screen could be missing for another reason.
    private var unsureTime = -TimeInterval.infinity

    public init() {}

    /// Control can begin, or not any more.
    public mutating func became(isReady: Bool) {
        if isReady, !self.isReady { beginsAlone = !wasTapStopped }
        self.isReady = isReady
    }

    public mutating func screenChanged(isOff: Bool, at time: TimeInterval) {
        if isScreenOff, !isOff { unsureTime = time }
        isScreenOff = isOff
    }

    /// Control-Option-Command-K, from wherever it was seen.
    public mutating func shortcutPressed(at time: TimeInterval) -> Command? {
        guard isAlone || isReady || isControlling, isNewPress(at: time) else { return nil }
        if isAlone { return connectDisplay() }
        return isControlling ? .end : begin()
    }

    /// The menu.
    public mutating func start(at time: TimeInterval) -> Command? {
        guard !isControlling, isReady, isNewPress(at: time) else { return nil }
        return begin()
    }

    /// Call it when anything changed, and about once a second. The iMac's display is no other screen.
    public mutating func look(hasOtherScreen: Bool, isLidClosed: Bool, at time: TimeInterval) -> Command? {
        if hasOtherScreen {
            goneTime = nil
            isAlone = false
            defer { beganAlone = false }
            return beganAlone ? .end : nil
        }
        let gone = goneTime ?? time
        goneTime = gone
        isAlone = time - gone >= Self.patience
        if isLidClosed { unsureTime = time }
        guard isAlone, time - unsureTime >= Self.patience, isReady, beginsAlone, !isControlling, !isScreenOff else { return nil }
        beganAlone = true
        return .begin
    }

    public mutating func began(at time: TimeInterval) {
        isControlling = true
        wasTapStopped = false
        pressTime = time
    }

    public mutating func ended(_ reason: InputControl.End, at time: TimeInterval) -> Command? {
        isControlling = false
        beganAlone = false
        switch reason {
        case .shortcut:
            pressTime = time
            return isAlone ? connectDisplay() : nil
        case .tapStopped:
            wasTapStopped = true
            beginsAlone = false
        default:
            break
        }
        return nil
    }

    private mutating func begin() -> Command? {
        beganAlone = false
        return isScreenOff ? nil : .begin
    }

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

    /// How often the panel takes a lost focus back for one password field. Another app may want it just as much.
    private static let tries = 5

    private enum State: Sendable { case off, tookFocus, blocked }
    private var state = State.off
    private var triesLeft = 0
    /// Only once for each loss.
    private var mayTake = true

    public init() {}

    /// `hasFocus` is whether the panel gets this Mac's keys now.
    public mutating func look(isOn: Bool, hasFocus: Bool = true) -> Step? {
        guard isOn else {
            defer { state = .off }
            return state == .blocked ? .hideProblem : nil
        }
        switch state {
        case .off:
            state = .tookFocus
            return .takeFocus
        case .tookFocus:
            state = .blocked
            (triesLeft, mayTake) = (Self.tries, true)
            return .showProblem
        case .blocked where hasFocus:
            mayTake = true
            return nil
        case .blocked:
            // Command-Tab, for example. What the user types must not go into that app.
            guard mayTake, triesLeft > 0 else { return nil }
            mayTake = false
            triesLeft -= 1
            return .takeFocus
        }
    }
}
