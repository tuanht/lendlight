/// Something on the Mac that needs the user. The menu shows only the first one, in this order.
/// The last four count only while sharing or following is switched on.
public enum MacProblem: CaseIterable, Sendable {
    case screenRecording, localNetwork, sharingHere, sharingOnIMac, followFailed, followPaused

    public var menuTitle: String {
        switch self {
        case .screenRecording: "Allow Screen Recording…"
        case .localNetwork: "Allow Local Network…"
        case .sharingHere: "Allow Accessibility for sharing…"
        case .sharingOnIMac: "Allow Accessibility on the iMac…"
        case .followFailed: "Turn off automatic brightness on the iMac…"
        case .followPaused: "Following is paused…"
        }
    }

    public static func first(of present: Set<MacProblem>) -> MacProblem? {
        allCases.first(where: present.contains)
    }
}
