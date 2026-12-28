/// What the iMac asks its user about a Mac.
public enum ApprovalQuestion: Equatable, Sendable {
    /// `name` as the Mac sent it.
    case display(name: String), control(name: String)

    public var title: String {
        switch self {
        case .display(let name): "Let “\(PeerName.shown(name))” use this iMac as its display?"
        case .control(let name): "Let “\(PeerName.shown(name))” control this iMac with its keyboard and trackpad?"
        }
    }

    public var detail: String {
        switch self {
        case .display: "It then connects by itself when the cable is in."
        case .control: "It will be able to type and click in every app here."
        }
    }
}
