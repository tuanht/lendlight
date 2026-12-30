import CryptoKit
import Foundation
import SystemConfiguration

/// Who this computer is, and whom it trusts.
public struct Credentials: Sendable {
    public enum Side: String, Sendable { case sender, receiver }

    public let identity: Identity
    public private(set) var trusted: TrustedPeers
    private let store: SecretStore

    public init(name: String, store: SecretStore) throws {
        self.init(identity: try .loadOrCreate(name: name, in: store), trusted: try .load(from: store), store: store)
    }

    private init(identity: Identity, trusted: TrustedPeers, store: SecretStore) {
        self.identity = identity
        self.trusted = trusted
        self.store = store
    }

    /// Neither of the two apps asked for its keys.
    private struct NoKeys: Error {}

    /// What the app saved. Only the two apps can call this.
    public static func saved() throws -> Credentials {
        let app = Bundle.main.bundleIdentifier
        guard let keychain = Keychain(bundleIdentifier: app), let folder = KeyFolder(bundleIdentifier: app) else { throw NoKeys() }
        return try Credentials(name: computerName, store: MovingStore(from: keychain, to: folder))
    }

    /// For tests on one Mac. With `isTrusted`, both sides use keys that everybody can read here, and trust
    /// each other's. Nothing is saved, and `saved` never returns these keys, so a cable never sees them.
    public static func loopback(_ side: Side, isTrusted: Bool) throws -> Credentials {
        guard isTrusted else { return try Credentials(name: computerName, store: MemoryStore()) }
        func identity(_ side: Side) throws -> Identity {
            let seed = Data(SHA256.hash(data: Data("lendlight loopback \(side.rawValue)".utf8)))
            return Identity(name: "Loopback \(side.rawValue)", key: try .init(rawRepresentation: seed))
        }
        let other = try identity(side == .sender ? .receiver : .sender)
        var trusted = TrustedPeers()
        trusted.add(other.publicKey, name: other.name)
        return Credentials(identity: try identity(side), trusted: trusted, store: MemoryStore())
    }

    /// Also takes the new name of a known peer, and saves only when something changed.
    /// Counts until the app ends even when saving throws.
    public mutating func trust(_ peer: Peer) throws {
        let before = trusted
        trusted.add(peer.publicKey, name: peer.name)
        if trusted != before { try trusted.save(to: store) }
    }

    public mutating func forget(_ publicKey: Data) throws {
        trusted.remove(publicKey)
        try trusted.save(to: store)
    }

    /// The user's answer whether this computer may use its keyboard and trackpad here. Does nothing for a stranger.
    /// It counts at once, and until the app ends. Call `saveTrusted` too, but only after the answer had its effect, because
    /// writing can take a while.
    public mutating func setMayControl(_ allowed: Bool, _ publicKey: Data) {
        trusted.setMayControl(allowed, publicKey)
    }

    public func saveTrusted() throws { try trusted.save(to: store) }

    /// For a test: the same computers with this answer for all of them. Nothing is saved, so the app still asks its user later.
    public func forOneRun(mayControl allowed: Bool) -> Credentials {
        var trusted = trusted
        for peer in trusted.all { trusted.setMayControl(allowed, peer.publicKey) }
        return Credentials(identity: identity, trusted: trusted, store: MemoryStore())
    }

    private static var computerName: String {
        SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ""
    }
}
