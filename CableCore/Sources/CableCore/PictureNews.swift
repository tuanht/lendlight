/// What the Mac tells the iMac about its picture and its screen, in the right order.
public struct PictureNews: Sendable {
    private var mode: ModeMessage?
    /// What the iMac should know, and what it was told.
    private var screen: ScreenStatus?, toldScreen: ScreenStatus?

    public init() {}

    /// The iMac was told that the picture follows.
    public var isOn: Bool { mode == .display }
    public var hasMode: Bool { mode != nil }

    /// The iMac at the other end knows nothing yet.
    public mutating func startConnection() {
        mode = nil
        toldScreen = nil
    }

    /// Gives the messages to send, as all of these do.
    public mutating func use(_ mode: ModeMessage) -> [Message] {
        self.mode = mode
        return [Message(type: .mode, payload: mode.encoded())] + screenNews()
    }

    public mutating func report(_ screen: ScreenStatus) -> [Message] {
        self.screen = screen
        return screenNews()
    }

    /// The status goes first, except in a new connection, which starts with a mode. With an old `active`, the iMac would take
    /// a Mac that sleeps for one that falls asleep, and turn off its own screen.
    public mutating func showDisplay(with screen: ScreenStatus) -> [Message] {
        report(screen) + use(.display)
    }

    private mutating func screenNews() -> [Message] {
        guard mode != nil, let screen, screen != toldScreen else { return [] }
        toldScreen = screen
        return [Message(type: .status, payload: screen.encoded())]
    }
}
