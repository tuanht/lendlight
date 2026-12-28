/// Decides whether the iMac's own pointer is hidden. The Mac's pointer is part of the picture.
public struct PicturePointer: Sendable {
    /// The space with the picture is the visible one.
    public var isInFront: Bool
    /// No other app is active.
    public var isActive: Bool
    public var showsBar = false
    /// A question waits for the user's click.
    public var isAsking = false

    public init(isInFront: Bool = false, isActive: Bool = false) {
        self.isInFront = isInFront
        self.isActive = isActive
    }

    public var isHidden: Bool { isInFront && isActive && !showsBar && !isAsking }
}
