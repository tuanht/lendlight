/// Whether the iMac shows the Mac's picture. What the iMac's user hid stays hidden until the Mac has answered, whatever it
/// sent before it heard of that.
public struct PictureVisibility: Sendable {
    /// What the Mac said last. Nil until its first `mode`.
    public private(set) var isOn: Bool?
    /// The user hid it, and the Mac hasn't answered yet.
    private var isHidden = false
    /// The user wants it back after all. It starts with the next `display`.
    private var isWantedAgain = false

    public init() {}

    public var isShown: Bool { isOn == true && !isHidden }

    public mutating func macUses(isOn: Bool) {
        self.isOn = isOn
        if !isOn || isWantedAgain {
            isHidden = false
            isWantedAgain = false
        }
    }

    public mutating func userHides() {
        // The Mac gives no answer when it shows nothing anyway.
        isHidden = isOn != false
        isWantedAgain = false
    }

    public mutating func userShows() {
        isWantedAgain = isHidden
    }
}
