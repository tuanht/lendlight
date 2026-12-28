/// What happened while the Mac caught its keyboard and trackpad, for the log. It has no place for a text or a value of the input,
/// so nothing that the user does can get into a log by way of it.
public enum CaptureReport: Equatable, Sendable {
    /// Why control ended, without the place where the pointer was.
    public enum Cause: String, Sendable {
        case shortcut, pushedBack, stoppedByIMac, silence, connection, screenOff, tapStopped, noPermission, timeLimit, noGuard, app

        public init(_ end: InputControl.End) {
            self = switch end {
            case .shortcut: .shortcut
            case .pushedBack: .pushedBack
            case .stoppedByIMac: .stoppedByIMac
            case .silence: .silence
            case .connection: .connection
            case .screenOff: .screenOff
            case .tapStopped: .tapStopped
            case .noPermission: .noPermission
            case .timeLimit: .timeLimit
            case .noGuard: .noGuard
            case .app: .app
            }
        }
    }

    case cannotBegin
    case noTap, noEdgeTap
    case began
    case ended(Cause)
    case guardGone

    public var text: String {
        switch self {
        case .cannotBegin: "control of the iMac can't begin now"
        case .noTap: "macOS refused to let Lendlight catch the keyboard and trackpad"
        case .noEdgeTap: "macOS refused to let Lendlight watch the pointer at the edge of the screen"
        case .began: "controlling the iMac"
        case .ended(let cause): "control of the iMac ended: \(cause.rawValue)"
        case .guardGone: "the guard for the pointer is gone"
        }
    }
}
