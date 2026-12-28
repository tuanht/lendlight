import CryptoKit
import Foundation

// Both sides of the handshake in docs/PROTOCOL.md, without any networking. A side that throws
// closes the connection.

/// Why the iMac refuses a Mac. The names are the wire format.
public enum Reason: String, Sendable {
    case busy, declined, badSignature, version, unknown
}

public enum Action: Equatable, Sendable {
    case send(Message)
    /// `name` as the Mac sent it. `ReceiverHandshake.answer` takes the click.
    case askUser(name: String)
    /// The connection is approved. Messages may be large from now on.
    case start
    /// Close the connection. The iMac sends `Message.refusal` first.
    case refuse(Reason)
}

/// Encrypts the input later. The iMac's `receive` is the Mac's `send`.
public struct SessionKeys: Sendable {
    public let send: SymmetricKey
    public let receive: SymmetricKey
}

extension Message {
    /// Tells the Mac why the iMac closes the connection.
    public static func refusal(_ reason: Reason) -> Message {
        .json(.decision, Decision(result: reason.rawValue))
    }

    fileprivate static func json(_ type: MessageType, _ value: some Encodable) -> Message {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings, whole numbers, booleans and bytes can always be written.
        return Message(type: type, payload: try! encoder.encode(value))
    }

    fileprivate func decoded<Value: Decodable>(as type: Value.Type) throws -> Value {
        guard let value = try? JSONDecoder().decode(type, from: payload) else { throw WireError.malformed }
        return value
    }
}

private let version = 1

private struct Version: Decodable {
    let version: Int
}

private struct Hello: Codable {
    var version = CableCore.version
    let name: String
    let key, nonce, exchange: Data
    /// Missing counts as false.
    let mayAsk: Bool?
}

private struct Welcome: Codable {
    var version = CableCore.version
    let name: String
    let key, nonce, exchange: Data
    let width, height: Int
}

private struct Proof: Codable {
    let signature: Data
}

private struct Decision: Codable {
    static let allowed = "allowed", waiting = "waiting"

    let result: String
}

/// What `hello` and `welcome` say together. Both sides sign it, and derive the keys from it.
private struct Transcript {
    let senderNonce, receiverNonce, senderKey, receiverKey, senderExchange, receiverExchange: Data

    init(_ hello: Hello, _ welcome: Welcome) throws {
        senderNonce = hello.nonce
        receiverNonce = welcome.nonce
        senderKey = hello.key
        receiverKey = welcome.key
        senderExchange = hello.exchange
        receiverExchange = welcome.exchange
        // With other lengths, two different transcripts could be the same bytes.
        guard [senderNonce, receiverNonce, senderKey, receiverKey, senderExchange, receiverExchange]
            .allSatisfy({ $0.count == 32 }) else { throw WireError.malformed }
    }

    private func signed(as role: Credentials.Side) -> Data {
        Data("lendlight-1\(role.rawValue)".utf8) + senderNonce + receiverNonce + senderKey + receiverKey
            + senderExchange + receiverExchange
    }

    func proof(by identity: Identity, as role: Credentials.Side) throws -> Message {
        .json(.proof, Proof(signature: try identity.sign(signed(as: role))))
    }

    func isProved(by message: Message, as role: Credentials.Side) throws -> Bool {
        let signature = try message.decoded(as: Proof.self).signature
        let key = try? Curve25519.Signing.PublicKey(rawRepresentation: role == .sender ? senderKey : receiverKey)
        return key?.isValidSignature(signature, for: signed(as: role)) ?? false
    }

    func keys(with own: Curve25519.KeyAgreement.PrivateKey, for role: Credentials.Side) throws -> SessionKeys {
        guard let other = try? Curve25519.KeyAgreement.PublicKey(
                  rawRepresentation: role == .sender ? receiverExchange : senderExchange),
              let secret = try? own.sharedSecretFromKeyAgreement(with: other),
              // Some public keys give this with every other key, so it would be no secret.
              secret.withUnsafeBytes({ $0.contains { $0 != 0 } }) else { throw WireError.malformed }
        func key(to side: Credentials.Side) -> SymmetricKey {
            secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: senderNonce + receiverNonce,
                                           sharedInfo: Data("lendlight-1 to \(side.rawValue)".utf8), outputByteCount: 32)
        }
        return SessionKeys(send: key(to: role == .sender ? .receiver : .sender), receive: key(to: role))
    }
}

private func makeNonce() -> Data {
    SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
}

/// The iMac's side of one connection.
public struct ReceiverHandshake: Sendable {
    private enum State {
        case hello
        case proof(Transcript, SessionKeys, name: String)
        case asking(SessionKeys)
        case done
    }

    /// Nil until `start`.
    public private(set) var sessionKeys: SessionKeys?
    /// Nil until the Mac proved its key.
    public private(set) var peer: Peer?

    private let identity: Identity
    private let width, height: Int
    private let exchange = Curve25519.KeyAgreement.PrivateKey()
    private var state = State.hello
    private var mayAsk = false

    /// `width` and `height` of the iMac's screen in pixels.
    public init(identity: Identity, width: Int, height: Int) {
        self.identity = identity
        self.width = width
        self.height = height
    }

    /// `isBusy` says that another connection has the screen, or waits for the user's answer.
    public mutating func receive(_ m: Message, trusted: TrustedPeers, isBusy: Bool) throws -> [Action] {
        switch (state, m.type) {
        case (.hello, .hello):
            // Before the other fields, which a newer version may have changed.
            guard try m.decoded(as: Version.self).version == version else { return refuse(.version) }
            let hello = try m.decoded(as: Hello.self)
            let welcome = Welcome(name: PeerName.shown(identity.name), key: identity.publicKey, nonce: makeNonce(),
                                  exchange: exchange.publicKey.rawRepresentation, width: width, height: height)
            let transcript = try Transcript(hello, welcome)
            mayAsk = hello.mayAsk ?? false
            state = .proof(transcript, try transcript.keys(with: exchange, for: .receiver), name: hello.name)
            return [.send(.json(.welcome, welcome)), .send(try transcript.proof(by: identity, as: .receiver))]
        case (.proof(let transcript, let keys, let name), .proof):
            guard try transcript.isProved(by: m, as: .sender) else { return refuse(.badSignature) }
            peer = Peer(name: name, publicKey: transcript.senderKey)
            if isBusy { return refuse(.busy) }
            if trusted.contains(transcript.senderKey) { return allow(keys) }
            guard mayAsk else { return refuse(.unknown) }
            state = .asking(keys)
            return [.send(.json(.decision, Decision(result: Decision.waiting))), .askUser(name: name)]
        default:
            throw WireError.malformed
        }
    }

    /// The user's click. Does nothing without an open question.
    public mutating func answer(allowed: Bool) -> [Action] {
        guard case .asking(let keys) = state else { return [] }
        return allowed ? allow(keys) : refuse(.declined)
    }

    private mutating func allow(_ keys: SessionKeys) -> [Action] {
        state = .done
        sessionKeys = keys
        return [.send(.json(.decision, Decision(result: Decision.allowed))), .start]
    }

    private mutating func refuse(_ reason: Reason) -> [Action] {
        state = .done
        return [.refuse(reason)]
    }
}

/// Another computer answered than the one that was announced.
public struct UnannouncedPeer: Error {}

/// The Mac's side of one connection.
public struct SenderHandshake: Sendable {
    private enum State {
        case new
        case welcome(Hello)
        case proof(Transcript, SessionKeys, name: String)
        case decision(SessionKeys)
        case done
    }

    /// Nil until `start`.
    public private(set) var sessionKeys: SessionKeys?
    /// Nil until the iMac proved its key.
    public private(set) var peer: Peer?
    /// The iMac's screen. Nil until its `welcome`.
    public private(set) var panel: PixelSize?
    /// The iMac shows its question, so an answer can take any time.
    public private(set) var isWaitingForUser = false

    private let identity: Identity
    private let announcedID: String?
    private let exchange = Curve25519.KeyAgreement.PrivateKey()
    private var state = State.new
    private var mayAsk = false

    /// `announcedID` is the `id` that the iMac announced, or nil over loopback, where nothing is announced.
    /// `receive` throws `UnannouncedPeer` when the iMac proves another key.
    public init(identity: Identity, announcedID: String?) {
        self.identity = identity
        self.announcedID = announcedID
    }

    /// Call it once. `mayAsk` is true only after a click on this Mac.
    public mutating func begin(mayAsk: Bool) -> [Action] {
        guard case .new = state else { return [] }
        self.mayAsk = mayAsk
        let hello = Hello(name: PeerName.shown(identity.name), key: identity.publicKey, nonce: makeNonce(),
                          exchange: exchange.publicKey.rawRepresentation, mayAsk: mayAsk)
        state = .welcome(hello)
        return [.send(.json(.hello, hello))]
    }

    public mutating func receive(_ m: Message, trusted: TrustedPeers) throws -> [Action] {
        switch (state, m.type) {
        case (.welcome(let hello), .welcome):
            guard try m.decoded(as: Version.self).version == version else { return refuse(.version) }
            let welcome = try m.decoded(as: Welcome.self)
            let sides = 1 ... FramePacket.maxSide
            guard sides.contains(welcome.width), sides.contains(welcome.height) else { throw WireError.malformed }
            panel = PixelSize(width: welcome.width, height: welcome.height)
            let transcript = try Transcript(hello, welcome)
            state = .proof(transcript, try transcript.keys(with: exchange, for: .sender), name: welcome.name)
            return []
        case (.welcome, .decision):
            // An iMac that doesn't know this version can't prove anything. No other decision counts before the proof.
            guard try m.decoded(as: Decision.self).result == Reason.version.rawValue else { throw WireError.malformed }
            return refuse(.version)
        case (.proof(let transcript, let keys, let name), .proof):
            guard try transcript.isProved(by: m, as: .receiver) else { return refuse(.badSignature) }
            guard announcedID == nil || announcedID == Identity.id(of: transcript.receiverKey) else {
                state = .done
                throw UnannouncedPeer()
            }
            peer = Peer(name: name, publicKey: transcript.receiverKey)
            state = .decision(keys)
            return [.send(try transcript.proof(by: identity, as: .sender))]
        case (.decision(let keys), .decision):
            return try decide(m.decoded(as: Decision.self).result, keys, trusted)
        default:
            throw WireError.malformed
        }
    }

    private mutating func decide(_ result: String, _ keys: SessionKeys, _ trusted: TrustedPeers) throws -> [Action] {
        switch result {
        case Decision.waiting:
            guard mayAsk, !isWaitingForUser else { throw WireError.malformed }
            isWaitingForUser = true
            return []
        case Decision.allowed:
            // The screen goes only to an iMac that was approved here or clicked just now.
            guard mayAsk || peer.map({ trusted.contains($0.publicKey) }) == true else { return refuse(.unknown) }
            state = .done
            isWaitingForUser = false
            sessionKeys = keys
            return [.start]
        default:
            guard let reason = Reason(rawValue: result) else { throw WireError.malformed }
            return refuse(reason)
        }
    }

    private mutating func refuse(_ reason: Reason) -> [Action] {
        state = .done
        isWaitingForUser = false
        return [.refuse(reason)]
    }
}
