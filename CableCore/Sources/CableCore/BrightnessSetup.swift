/// Decides when the instructions for turning off the iMac's automatic brightness open by themselves: only as the direct
/// result of the user's switch, and once for it. Use one for each connection.
public struct SetupSheetRule: Sendable {
    public enum Step: Sendable { case open, close, stay }

    private let knownUnreadable: Bool
    /// The user has just switched following on, and the iMac hasn't settled it yet.
    private var isPending = false

    /// `knownUnreadable` when the user has read before that the setting of this iMac can't be checked.
    public init(knownUnreadable: Bool) {
        self.knownUnreadable = knownUnreadable
    }

    public mutating func switchedOn() {
        isPending = true
    }

    /// With each `state` of the iMac.
    public mutating func received(automatic: BrightnessMessage.Automatic, following: BrightnessMessage.Following) -> Step {
        if automatic == .off {
            if following == .following { isPending = false }
            return .close
        }
        guard isPending, following == .failed || automatic == .unknown else { return .stay }
        isPending = false
        return automatic == .unknown && knownUnreadable ? .stay : .open
    }
}

/// The instructions on the Mac for turning off the iMac's automatic brightness, and what the user did about it so far.
public struct BrightnessSetup: Sendable {
    public struct Sheet: Equatable, Sendable {
        /// The setting can't be checked. Otherwise it couldn't be turned off.
        public var isUnreadable: Bool
        /// The iMac shows its display settings instead of the picture.
        public var isShowingSettings: Bool

        public init(isUnreadable: Bool, isShowingSettings: Bool) {
            self.isUnreadable = isUnreadable
            self.isShowingSettings = isShowingSettings
        }
    }

    /// Nil while it is closed.
    public private(set) var sheet: Sheet?
    /// Following was switched off after the user had turned the iMac's automatic brightness off by hand.
    public private(set) var mayTurnOnAgain = false
    /// The user has read that the setting of the connected iMac can't be checked. Save it for each iMac.
    public private(set) var knownUnreadable = false
    /// From the last `state` of the iMac. Nil without one.
    public private(set) var automatic: BrightnessMessage.Automatic?
    /// `paused` stays until the user wants to follow again. The iMac forgets it when it has no level to follow for a while.
    public private(set) var following = BrightnessMessage.Following.none

    private var rule = SetupSheetRule(knownUnreadable: false)
    private var isConnected = false
    private var wasTurnedOffByHand = false

    public init() {}

    /// Save it for each iMac.
    public var isPaused: Bool { following == .paused }

    public mutating func connected(knownUnreadable: Bool, isPaused: Bool) {
        disconnected()
        isConnected = true
        following = isPaused ? .paused : .none
        self.knownUnreadable = knownUnreadable
        rule = SetupSheetRule(knownUnreadable: knownUnreadable)
    }

    /// The iMac shows no settings without a connection either.
    public mutating func disconnected() {
        isConnected = false
        automatic = nil
        following = .none
        sheet = nil
    }

    /// The iMac shows no picture any more, and no settings in its place. The connection goes on.
    public mutating func pictureEnded() {
        rule = SetupSheetRule(knownUnreadable: knownUnreadable)
        sheet = nil
    }

    /// A `state` of the iMac. Returns what to tell it.
    public mutating func received(automatic: BrightnessMessage.Automatic,
                                  following: BrightnessMessage.Following) -> [BrightnessMessage] {
        // Only the user's own switch gets it going again.
        if automatic == .off, isPaused || self.following == .failed && following == .following { wasTurnedOffByHand = true }
        if automatic == .on {
            wasTurnedOffByHand = false
            mayTurnOnAgain = false
        }
        self.automatic = automatic
        if automatic == .off {
            self.following = following == .paused ? .none : following
        } else if !isPaused {
            self.following = following
        }
        switch rule.received(automatic: automatic, following: following) {
        case .open: showHow()
        // The iMac shows the picture again by itself, unless `showSettings` was still on its way to it.
        case .close: return close()
        case .stay: break
        }
        return []
    }

    // MARK: The user. These return what to tell the iMac.

    public mutating func switched(isOn: Bool) -> [BrightnessMessage] {
        mayTurnOnAgain = !isOn && wasTurnedOffByHand
        followAgain()
        guard !isOn else {
            if isConnected { rule.switchedOn() }
            return []
        }
        wasTurnedOffByHand = false
        rule = SetupSheetRule(knownUnreadable: knownUnreadable)
        return close()
    }

    public mutating func followAgain() {
        if isPaused { following = .none }
    }

    public mutating func showHow() {
        guard isConnected, sheet == nil else { return }
        sheet = Sheet(isUnreadable: automatic == .unknown, isShowingSettings: false)
    }

    /// The button that changes between the picture and the settings on the iMac.
    public mutating func toggleSettings() -> [BrightnessMessage] {
        guard let isShowing = sheet?.isShowingSettings else { return [] }
        sheet?.isShowingSettings = !isShowing
        return [isShowing ? .hideSettings : .showSettings]
    }

    /// The iMac sent `hideSettings`.
    public mutating func iMacShowsPicture() {
        sheet?.isShowingSettings = false
    }

    /// "Not Now" or "Done".
    public mutating func dismiss() -> [BrightnessMessage] {
        if sheet?.isUnreadable == true {
            knownUnreadable = true
            rule = SetupSheetRule(knownUnreadable: true)
        }
        return close()
    }

    /// The main window. Nothing may open in it later.
    public mutating func windowClosed() -> [BrightnessMessage] {
        mayTurnOnAgain = false
        rule = SetupSheetRule(knownUnreadable: knownUnreadable)
        return close()
    }

    /// Without the sheet, nothing on the Mac would bring the picture back.
    private mutating func close() -> [BrightnessMessage] {
        defer { sheet = nil }
        return sheet?.isShowingSettings == true ? [.hideSettings] : []
    }
}
