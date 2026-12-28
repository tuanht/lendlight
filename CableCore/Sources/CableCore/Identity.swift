import CryptoKit
import Foundation

/// The key that a computer proves itself with, made once and then kept.
public struct Identity: Sendable {
    private static let account = "identity"

    public let name: String
    public let publicKey: Data
    private let key: Curve25519.Signing.PrivateKey

    /// Makes a new key and saves it nowhere.
    public init(name: String) {
        self.init(name: name, key: Curve25519.Signing.PrivateKey())
    }

    init(name: String, key: Curve25519.Signing.PrivateKey) {
        self.name = name
        self.key = key
        publicKey = key.publicKey.rawRepresentation
    }

    public func sign(_ data: Data) throws -> Data {
        try key.signature(for: data)
    }

    /// Keeps the key in the login Keychain. Only the two apps can call this.
    public static func loadOrCreate(name: String) throws -> Identity {
        guard let keychain = Keychain(bundleIdentifier: Bundle.main.bundleIdentifier) else { throw NoKeychain() }
        return try loadOrCreate(name: name, in: keychain)
    }

    /// Throws when a saved key can't be read, because a new one would make the other side ask again.
    public static func loadOrCreate(name: String, in store: SecretStore) throws -> Identity {
        if let saved = try store.read(account) {
            return Identity(name: name, key: try Curve25519.Signing.PrivateKey(rawRepresentation: saved))
        }
        let key = Curve25519.Signing.PrivateKey()
        try store.write(key.rawRepresentation, as: account)
        return Identity(name: name, key: key)
    }

    /// Short enough to announce. It only tells entries apart: anybody can announce it, so it proves nothing.
    public static func id(of publicKey: Data) -> String {
        SHA256.hash(data: publicKey).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

public struct NoKeychain: Error {
    public init() {}
}

/// The other side of a connection, once it proved that the key is its own.
public struct Peer: Codable, Equatable, Sendable {
    public let name: String
    public let publicKey: Data

    public init(name: String, publicKey: Data) {
        self.name = name
        self.publicKey = publicKey
    }
}

/// The computers that the user approved.
public struct TrustedPeers: Equatable, Sendable {
    private static let account = "trusted"

    public private(set) var all: [Peer] = []

    public init() {}

    public func contains(_ publicKey: Data) -> Bool {
        all.contains { $0.publicKey == publicKey }
    }

    /// A known key only gets the new name.
    public mutating func add(_ publicKey: Data, name: String) {
        let peer = Peer(name: PeerName.shown(name), publicKey: publicKey)
        if let index = all.firstIndex(where: { $0.publicKey == publicKey }) {
            all[index] = peer
        } else {
            all.append(peer)
        }
    }

    public mutating func remove(_ publicKey: Data) {
        all.removeAll { $0.publicKey == publicKey }
    }

    public static func load(from store: SecretStore) throws -> TrustedPeers {
        var peers = TrustedPeers()
        if let saved = try store.read(account) { peers.all = try JSONDecoder().decode([Peer].self, from: saved) }
        return peers
    }

    public func save(to store: SecretStore) throws {
        try store.write(JSONEncoder().encode(all), as: Self.account)
    }
}
