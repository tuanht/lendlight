/// How the connection to an iMac is going, for `IMacLink`. `ConnectionPolicy` decides what happens. This only
/// remembers what the user should see of it.
public struct LinkProgress: Equatable, Sendable {
    /// The iMac that `connection` is about.
    public private(set) var id: String?

    private var state = IMacLink.Connection.none
    /// The iMac said in the last try that the versions don't match, but not who it is. It can't prove that, because an iMac
    /// with another version can't finish the handshake.
    private var hasOtherVersion = false

    public init() {}

    public var connection: IMacLink.Connection {
        switch state {
        // The Mac goes on trying, but only an update helps.
        case .connecting, .lost: hasOtherVersion ? .refused(.version) : state
        default: state
        }
    }

    public mutating func trying(_ id: String) {
        if id != self.id { self = LinkProgress() }
        self.id = id
        if state != .lost { state = .connecting }
    }

    /// The iMac asks its user.
    public mutating func asking() {
        become(.asking)
    }

    public mutating func connected() {
        become(.connected)
    }

    /// The iMac proved its key first.
    public mutating func refused(_ reason: Reason) {
        become(.refused(reason))
    }

    /// The try ended without an answer that counts. `unprovenRefusal` is one from somebody who didn't prove to be the iMac.
    public mutating func failed(unprovenRefusal: Reason?, willRetry: Bool) {
        guard willRetry else { return stopped() }
        hasOtherVersion = unprovenRefusal == .version
    }

    /// The connection ended by itself, or the question on the iMac.
    public mutating func ended(willRetry: Bool) {
        guard willRetry else { return stopped() }
        become(state == .connected ? .lost : .connecting)
    }

    /// The user or the policy wants no connection now.
    public mutating func stopped() {
        become(.none)
    }

    /// Call it whenever the list of iMacs or cables may have changed, with the `id` of all that are announced, and of those
    /// that are `ready`.
    public mutating func looked(announced: Set<String>, ready: Set<String>, hasCable: Bool) {
        // With the cable out, this is no longer the connection that was lost.
        if !hasCable, state == .lost { state = .none }
        guard let id else { return }
        if !announced.contains(id) { hasOtherVersion = false }
        if ready.contains(id), state == .refused(.busy) { state = .none }
    }

    private mutating func become(_ state: IMacLink.Connection) {
        self.state = state
        hasOtherVersion = false
    }
}
