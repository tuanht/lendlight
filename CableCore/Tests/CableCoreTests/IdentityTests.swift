import CableCore
import CryptoKit
import XCTest

final class IdentityTests: XCTestCase {
    func testTheKeyStaysTheSame() throws {
        let store = MemoryStore()
        let first = try Identity.loadOrCreate(name: "iMac", in: store)
        let second = try Identity.loadOrCreate(name: "Renamed", in: store)
        XCTAssertEqual(first.publicKey, second.publicKey)
        XCTAssertEqual(second.name, "Renamed")
        XCTAssertNotEqual(first.publicKey, try Identity.loadOrCreate(name: "iMac", in: MemoryStore()).publicKey)
    }

    func testSignatureFitsThePublicKey() throws {
        let identity = Identity(name: "iMac"), text = Data("text".utf8)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: identity.publicKey)
        XCTAssertTrue(key.isValidSignature(try identity.sign(text), for: text))
    }

    /// A new key would make the iMac ask again, so an unreadable one must not be replaced silently.
    func testAnUnreadableKeyIsNotReplaced() throws {
        let broken = MemoryStore()
        try broken.write(Data([1, 2, 3]), as: "identity")
        XCTAssertThrowsError(try Identity.loadOrCreate(name: "iMac", in: broken))
        XCTAssertEqual(try broken.read("identity"), Data([1, 2, 3]))

        let locked = LockedStore()
        XCTAssertThrowsError(try Identity.loadOrCreate(name: "iMac", in: locked))
        XCTAssertFalse(locked.wasWritten)
    }

    func testIDIsTheStartOfTheHash() {
        // SHA-256 of 32 zero bytes.
        XCTAssertEqual(Identity.id(of: Data(count: 32)), "66687aadf862bd77")
    }

    func testTrustedPeers() throws {
        let key = Identity(name: "").publicKey, other = Identity(name: "").publicKey
        var peers = TrustedPeers()
        XCTAssertFalse(peers.contains(key))
        peers.add(key, name: "MacBook\nPro\u{202E}")
        peers.add(other, name: "mini")
        peers.add(key, name: "Renamed")
        XCTAssertTrue(peers.contains(key))
        XCTAssertEqual(peers.all.map(\.name), ["Renamed", "mini"], "one entry per key")

        let store = MemoryStore()
        try peers.save(to: store)
        XCTAssertEqual(try TrustedPeers.load(from: store), peers)
        peers.remove(key)
        XCTAssertFalse(peers.contains(key))
        XCTAssertTrue(peers.contains(other))
        XCTAssertEqual(try TrustedPeers.load(from: MemoryStore()), TrustedPeers())
    }

    func testCredentialsRememberWhomTheyTrust() throws {
        let store = MemoryStore(), peer = Peer(name: "MacBook Pro", publicKey: Identity(name: "").publicKey)
        var credentials = try Credentials(name: "iMac", store: store)
        try credentials.trust(peer)
        XCTAssertTrue(try Credentials(name: "iMac", store: store).trusted.contains(peer.publicKey))
        try credentials.forget(peer.publicKey)
        XCTAssertFalse(credentials.trusted.contains(peer.publicKey))
        XCTAssertFalse(try Credentials(name: "iMac", store: store).trusted.contains(peer.publicKey))
    }

    func testARenamedPeerIsSavedOnce() throws {
        let store = CountingStore(), key = Identity(name: "").publicKey
        var credentials = try Credentials(name: "iMac", store: store)
        try credentials.trust(Peer(name: "MacBook Pro", publicKey: key))
        let writes = store.writes
        try credentials.trust(Peer(name: "MacBook Pro\n", publicKey: key))
        XCTAssertEqual(store.writes, writes, "shown the same, so nothing changed")
        try credentials.trust(Peer(name: "Renamed", publicKey: key))
        XCTAssertEqual(store.writes, writes + 1)
        XCTAssertEqual(try Credentials(name: "iMac", store: store).trusted.all, [Peer(name: "Renamed", publicKey: key)])
    }

    func testOnlyLoopbackTrustsTheTestKeys() throws {
        let sender = try Credentials.loopback(.sender, isTrusted: true)
        let receiver = try Credentials.loopback(.receiver, isTrusted: true)
        XCTAssertTrue(sender.trusted.contains(receiver.identity.publicKey))
        XCTAssertTrue(receiver.trusted.contains(sender.identity.publicKey))

        let real = try Credentials(name: "iMac", store: MemoryStore())
        XCTAssertFalse(real.trusted.contains(sender.identity.publicKey))
        let untrusted = try Credentials.loopback(.receiver, isTrusted: false)
        XCTAssertFalse(untrusted.trusted.contains(sender.identity.publicKey))
        XCTAssertNotEqual(untrusted.identity.publicKey, receiver.identity.publicKey)
    }

    /// Tests have another bundle identifier, so they can't reach the keys of the apps.
    func testOnlyTheAppsReachTheirKeys() {
        for bundleIdentifier in [Bundle.main.bundleIdentifier, nil] {
            XCTAssertNil(Keychain(bundleIdentifier: bundleIdentifier))
            XCTAssertNil(KeyFolder(bundleIdentifier: bundleIdentifier))
        }
        for bundleIdentifier in ["dev.lendlight.sender", "dev.lendlight.receiver"] {
            XCTAssertNotNil(Keychain(bundleIdentifier: bundleIdentifier))
            XCTAssertNotNil(KeyFolder(bundleIdentifier: bundleIdentifier))
        }
        XCTAssertThrowsError(try Credentials.saved())
    }
}

private final class LockedStore: SecretStore, @unchecked Sendable {
    private(set) var wasWritten = false
    func read(_ account: String) throws -> Data? { throw CocoaError(.fileReadNoPermission) }
    func write(_ data: Data, as account: String) throws { wasWritten = true }
}

private final class CountingStore: SecretStore, @unchecked Sendable {
    private let store = MemoryStore()
    private(set) var writes = 0
    func read(_ account: String) throws -> Data? { try store.read(account) }
    func write(_ data: Data, as account: String) throws {
        writes += 1
        try store.write(data, as: account)
    }
}
