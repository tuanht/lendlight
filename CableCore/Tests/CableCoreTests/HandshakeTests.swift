import CableCore
import CryptoKit
import XCTest

final class HandshakeTests: XCTestCase {
    private let mac = Identity(name: "MacBook Pro")
    private let iMac = Identity(name: "iMac")
    private lazy var sender = SenderHandshake(identity: mac, announcedID: nil)
    private lazy var receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
    /// What each side approved before.
    private var macTrusts = TrustedPeers(), iMacTrusts = TrustedPeers()

    // MARK: The usual ways

    func testKnownPeerStartsWithoutAsking() throws {
        trustEachOther()
        let (onIMac, onMac) = try run(mayAsk: true)
        XCTAssertEqual(kinds(onIMac), ["welcome", "proof", "allowed", "start"])
        XCTAssertEqual(onMac.last, .start)
        XCTAssertEqual(receiver.peer, Peer(name: "MacBook Pro", publicKey: mac.publicKey))
        XCTAssertEqual(sender.peer, Peer(name: "iMac", publicKey: iMac.publicKey))
        XCTAssertEqual(sender.panel, PixelSize(width: 5120, height: 2880))
    }

    func testUnknownPeerAsksThenStartsOnAllow() throws {
        let (onIMac, onMac) = try run(mayAsk: true)
        XCTAssertEqual(kinds(onIMac), ["welcome", "proof", "waiting", "ask MacBook Pro"])
        XCTAssertFalse(onMac.contains(.start))
        XCTAssertTrue(sender.isWaitingForUser)

        let answer = receiver.answer(allowed: true)
        XCTAssertEqual(kinds(answer), ["allowed", "start"])
        XCTAssertEqual(try deliver(answer), [.start])
        XCTAssertEqual(receiver.answer(allowed: true), [], "a second click")
    }

    func testUnknownPeerIsRefusedOnDecline() throws {
        _ = try run(mayAsk: true)
        XCTAssertEqual(receiver.answer(allowed: false), [.refuse(.declined)])
        XCTAssertEqual(try sender.receive(.refusal(.declined), trusted: macTrusts), [.refuse(.declined)])
        XCTAssertNil(receiver.sessionKeys)
        XCTAssertNil(sender.sessionKeys)
        XCTAssertEqual(receiver.answer(allowed: true), [])
    }

    func testAnswerWithoutAQuestionDoesNothing() throws {
        XCTAssertEqual(receiver.answer(allowed: true), [])
        _ = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        XCTAssertEqual(receiver.answer(allowed: true), [])
        XCTAssertNil(receiver.sessionKeys)
    }

    func testSameNameWithNewKeyAsksAgain() throws {
        iMacTrusts.add(Identity(name: "MacBook Pro").publicKey, name: "MacBook Pro")
        XCTAssertEqual(kinds(try run(mayAsk: true).onIMac).last, "ask MacBook Pro")
    }

    func testUnknownPeerWithoutAClickIsNotAsked() throws {
        let (onIMac, onMac) = try run(mayAsk: false)
        XCTAssertEqual(kinds(onIMac), ["welcome", "proof", "refuse unknown"])
        XCTAssertEqual(onMac.last, .refuse(.unknown))
        XCTAssertEqual(sender.peer?.publicKey, iMac.publicKey, "the Mac removes this one")
    }

    func testKnownPeerNeedsNoClick() throws {
        trustEachOther()
        let (onIMac, onMac) = try run(mayAsk: false)
        XCTAssertEqual(kinds(onIMac).last, "start")
        XCTAssertEqual(onMac.last, .start)
    }

    func testMissingMayAskCountsAsFalse() throws {
        let hello = try change(hello(mayAsk: true)) { $0["mayAsk"] = nil }
        // The proof doesn't cover `mayAsk`, so it still fits.
        let welcome = try receiver.receive(hello, trusted: iMacTrusts, isBusy: false)
        let proof = try deliver(welcome)
        XCTAssertEqual(try receiver.receive(message(in: proof), trusted: iMacTrusts, isBusy: false), [.refuse(.unknown)])
    }

    func testSecondSenderGetsBusy() throws {
        let (onIMac, onMac) = try run(mayAsk: true, isBusy: true)
        XCTAssertEqual(kinds(onIMac), ["welcome", "proof", "refuse busy"])
        XCTAssertEqual(onMac.last, .refuse(.busy))
    }

    /// The Mac forgot this iMac, but the iMac still knows the Mac.
    func testTheMacNeedsAClickToo() throws {
        iMacTrusts.add(mac.publicKey, name: "MacBook Pro")
        XCTAssertEqual(try run(mayAsk: false).onMac.last, .refuse(.unknown))
        XCTAssertNil(sender.sessionKeys)

        sender = SenderHandshake(identity: mac, announcedID: nil)
        receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
        XCTAssertEqual(try run(mayAsk: true).onMac.last, .start)
    }

    // MARK: Proofs

    func testReplayedProofIsRefused() throws {
        trustEachOther()
        let welcome = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        let oldProof = try message(in: deliver(welcome))

        // The same hello again, but the iMac has a new nonce.
        sender = SenderHandshake(identity: mac, announcedID: nil)
        receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
        _ = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        XCTAssertEqual(try receiver.receive(oldProof, trusted: iMacTrusts, isBusy: false), [.refuse(.badSignature)])
        XCTAssertNil(receiver.peer)
        XCTAssertNil(receiver.sessionKeys)
    }

    func testChangedExchangeKeyIsRefused() throws {
        trustEachOther()
        let other = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        // Somebody in between replaces the Mac's key, and then the iMac's.
        let changed = try change(hello(mayAsk: true)) { $0["exchange"] = other }
        let answers = try receiver.receive(changed, trusted: iMacTrusts, isBusy: false)
        XCTAssertEqual(try deliver(answers).last, .refuse(.badSignature), "the Mac sees it first")

        sender = SenderHandshake(identity: mac, announcedID: nil)
        receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
        let welcome = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        _ = try sender.receive(change(message(in: [welcome[0]])) { $0["exchange"] = other }, trusted: macTrusts)
        XCTAssertEqual(try sender.receive(message(in: [welcome[1]]), trusted: macTrusts), [.refuse(.badSignature)])
        XCTAssertNil(sender.peer)
    }

    func testTheIMacChecksTheExchangeKeyItself() throws {
        trustEachOther()
        let mine = hello(mayAsk: true)
        let other = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        let welcome = try receiver.receive(change(mine) { $0["exchange"] = other }, trusted: iMacTrusts, isBusy: false)
        // A second iMac answers the real hello, so that the Mac makes a valid proof over the real key.
        var honest = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
        let proof = try message(in: deliver(honest.receive(mine, trusted: iMacTrusts, isBusy: false)))
        XCTAssertEqual(welcome.count, 2)
        XCTAssertEqual(try receiver.receive(proof, trusted: iMacTrusts, isBusy: false), [.refuse(.badSignature)])
    }

    /// Without the role in the signature, the Mac's own proof could be sent back to it.
    func testAProofOfTheOtherRoleIsRefused() throws {
        trustEachOther()
        let welcome = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        XCTAssertEqual(try receiver.receive(message(in: [welcome[1]]), trusted: iMacTrusts, isBusy: false),
                       [.refuse(.badSignature)])
    }

    /// Anybody on the cable can announce the `id` of the user's iMac.
    func testAnotherComputerThanAnnouncedGetsNothing() throws {
        trustEachOther()
        sender = SenderHandshake(identity: mac, announcedID: Identity.id(of: Identity(name: "iMac").publicKey))
        let welcome = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        XCTAssertEqual(try sender.receive(message(in: [welcome[0]]), trusted: macTrusts), [])
        XCTAssertThrowsError(try sender.receive(message(in: [welcome[1]]), trusted: macTrusts)) { XCTAssertTrue($0 is UnannouncedPeer) }
        XCTAssertNil(sender.peer, "so nothing is trusted or forgotten")
        XCTAssertThrowsError(try sender.receive(message(in: [welcome[1]]), trusted: macTrusts), "it stays closed")
        XCTAssertNil(sender.sessionKeys)
    }

    func testTheAnnouncedComputerStarts() throws {
        trustEachOther()
        sender = SenderHandshake(identity: mac, announcedID: Identity.id(of: iMac.publicKey))
        XCTAssertEqual(try run(mayAsk: false).onMac.last, .start)
    }

    // MARK: Versions

    func testNewerVersionIsRefused() throws {
        let newer = Message(type: .hello, payload: Data(#"{"version":2,"somethingNew":[1]}"#.utf8))
        XCTAssertEqual(try receiver.receive(newer, trusted: iMacTrusts, isBusy: false), [.refuse(.version)])

        _ = sender.begin(mayAsk: true)
        XCTAssertEqual(try sender.receive(Message(type: .welcome, payload: newer.payload), trusted: macTrusts),
                       [.refuse(.version)])
    }

    func testAnOlderReceiverCanRefuseTheVersion() throws {
        _ = sender.begin(mayAsk: true)
        XCTAssertEqual(try sender.receive(.refusal(.version), trusted: macTrusts), [.refuse(.version)])
    }

    // MARK: Keys

    func testBothSidesGetMatchingKeys() throws {
        _ = try run(mayAsk: true)
        XCTAssertNil(receiver.sessionKeys)
        XCTAssertNil(sender.sessionKeys)
        _ = try deliver(receiver.answer(allowed: true))
        let onMac = try XCTUnwrap(sender.sessionKeys), onIMac = try XCTUnwrap(receiver.sessionKeys)
        XCTAssertEqual(onMac.send, onIMac.receive)
        XCTAssertEqual(onMac.receive, onIMac.send)
        XCTAssertNotEqual(onMac.send, onMac.receive)
        XCTAssertEqual(onMac.send.bitCount, 256)
    }

    // MARK: Permission to control

    func testDisplayApprovalDoesNotAllowInput() {
        iMacTrusts.add(mac.publicKey, name: "MacBook Pro")
        XCTAssertTrue(iMacTrusts.contains(mac.publicKey))
        XCTAssertNil(iMacTrusts.mayControl(mac.publicKey))
    }

    func testPermissionToControlIsKeptPerKey() throws {
        trustEachOther()
        iMacTrusts.add(iMac.publicKey, name: "Another")
        for allowed in [true, false] {
            iMacTrusts.setMayControl(allowed, mac.publicKey)
            iMacTrusts.add(mac.publicKey, name: "Renamed")
            let store = MemoryStore()
            try iMacTrusts.save(to: store)
            let loaded = try TrustedPeers.load(from: store)
            XCTAssertEqual(loaded, iMacTrusts)
            XCTAssertEqual(loaded.mayControl(mac.publicKey), allowed)
            XCTAssertNil(loaded.mayControl(iMac.publicKey))
        }
    }

    func testAStrangerGetsNoPermissionToControl() {
        iMacTrusts.setMayControl(true, mac.publicKey)
        XCTAssertNil(iMacTrusts.mayControl(mac.publicKey))
        XCTAssertFalse(iMacTrusts.contains(mac.publicKey))
        iMacTrusts.add(mac.publicKey, name: "MacBook Pro")
        XCTAssertNil(iMacTrusts.mayControl(mac.publicKey), "also not later")
    }

    func testForgettingRemovesThePermissionToControl() throws {
        iMacTrusts.add(mac.publicKey, name: "MacBook Pro")
        iMacTrusts.setMayControl(true, mac.publicKey)
        let store = MemoryStore()
        try iMacTrusts.save(to: store)
        var credentials = try Credentials(name: "iMac", store: store)
        XCTAssertEqual(credentials.trusted.mayControl(mac.publicKey), true)
        try credentials.forget(mac.publicKey)
        XCTAssertNil(credentials.trusted.mayControl(mac.publicKey))
        try credentials.trust(Peer(name: "MacBook Pro", publicKey: mac.publicKey))
        XCTAssertNil(try Credentials(name: "iMac", store: store).trusted.mayControl(mac.publicKey))
    }

    func testThePermissionToControlIsSaved() throws {
        let store = MemoryStore()
        var credentials = try Credentials(name: "iMac", store: store)
        credentials.setMayControl(true, mac.publicKey)
        try credentials.saveTrusted()
        XCTAssertNil(credentials.trusted.mayControl(mac.publicKey), "not for a stranger")
        try credentials.trust(Peer(name: "MacBook Pro", publicKey: mac.publicKey))
        for allowed in [true, false] {
            credentials.setMayControl(allowed, mac.publicKey)
            try credentials.saveTrusted()
            XCTAssertEqual(credentials.trusted.mayControl(mac.publicKey), allowed)
            XCTAssertEqual(try Credentials(name: "iMac", store: store).trusted.mayControl(mac.publicKey), allowed)
        }
    }

    /// A test lets every approved Mac control the iMac, but the app must still ask later.
    func testAPermissionForOneRunIsNotSaved() throws {
        let store = MemoryStore()
        var credentials = try Credentials(name: "iMac", store: store)
        try credentials.trust(Peer(name: "MacBook Pro", publicKey: mac.publicKey))
        var run = credentials.forOneRun(mayControl: true)
        XCTAssertEqual(run.identity.publicKey, credentials.identity.publicKey)
        XCTAssertEqual(run.trusted.mayControl(mac.publicKey), true)
        XCTAssertFalse(run.trusted.contains(iMac.publicKey))
        try run.trust(Peer(name: "Renamed", publicKey: mac.publicKey))
        let saved = try Credentials(name: "iMac", store: store).trusted
        XCTAssertEqual(saved, credentials.trusted)
        XCTAssertNil(saved.mayControl(mac.publicKey))
    }

    /// What the apps saved before there was a permission to control.
    func testAnOlderApprovalIsStillReadable() throws {
        let store = MemoryStore(), key = Data(repeating: 7, count: 32)
        let old = Data(#"[{"name":"MacBook Pro","publicKey":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc="}]"#.utf8)
        try store.write(old, as: "trusted")
        var peers = try TrustedPeers.load(from: store)
        XCTAssertEqual(peers.all, [Peer(name: "MacBook Pro", publicKey: key)])
        XCTAssertNil(peers.mayControl(key))

        // The older app reads a list of these, and can still do so.
        peers.setMayControl(true, key)
        try peers.save(to: store)
        let saved = try XCTUnwrap(store.read("trusted"))
        XCTAssertEqual(try JSONDecoder().decode([Peer].self, from: saved), peers.all)
    }

    // MARK: The wire format

    func testMessagesAreJSONWithSortedKeys() throws {
        let hello = String(decoding: hello(mayAsk: true).payload, as: UTF8.self)
        XCTAssertNotNil(hello.wholeMatch(of:
            #/\{"exchange":"[^"]{44}","key":"[^"]{44}","mayAsk":true,"name":"MacBook Pro","nonce":"[^"]{44}","version":1\}/#), hello)
        XCTAssertEqual(String(decoding: Message.refusal(.declined).payload, as: UTF8.self), #"{"result":"declined"}"#)
        XCTAssertEqual(Message.refusal(.declined).type, .decision)
    }

    func testOverlongNamesStillFit() throws {
        sender = SenderHandshake(identity: Identity(name: String(repeating: "\u{1}é", count: 3000)), announcedID: nil)
        XCTAssertLessThanOrEqual(hello(mayAsk: true).payload.count, 4096)
    }

    // MARK: Untrusted input

    func testBrokenHellosAreMalformed() throws {
        let good = hello(mayAsk: true)
        let short = Data(count: 31).base64EncodedString()
        let changes: [(String, Any?)] = [
            ("nonce", short), ("key", short), ("exchange", short), ("nonce", nil), ("key", 5), ("name", nil),
            ("name", ["a"]), ("mayAsk", "yes"), ("version", "1"), ("version", nil), ("nonce", "not base64"),
            // No secret comes out of this one, whatever the other key is.
            ("exchange", Data(count: 32).base64EncodedString()),
        ]
        for (field, value) in changes {
            let bad = try change(good) { $0[field] = value }
            var receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
            assertMalformed("\(field) = \(value ?? "missing")") { try receiver.receive(bad, trusted: TrustedPeers(), isBusy: false) }
        }
        for junk in ["", "[]", "null", "{", "\u{0}", String(repeating: "[", count: 4096)] {
            var receiver = ReceiverHandshake(identity: iMac, width: 5120, height: 2880)
            assertMalformed(junk) { try receiver.receive(Message(type: .hello, payload: Data(junk.utf8)), trusted: TrustedPeers(), isBusy: false) }
        }
    }

    func testBrokenWelcomesAreMalformed() throws {
        let mine = hello(mayAsk: true)
        let good = try message(in: [receiver.receive(mine, trusted: iMacTrusts, isBusy: false)[0]])
        for (field, value) in [("width", 0), ("height", -1), ("width", 100_000), ("height", 1.5), ("width", nil)] as [(String, Any?)] {
            var sender = sender
            let bad = try change(good) { $0[field] = value }
            assertMalformed(field) { try sender.receive(bad, trusted: TrustedPeers()) }
        }
    }

    func testBrokenProofsAreMalformed() throws {
        _ = try receiver.receive(hello(mayAsk: true), trusted: iMacTrusts, isBusy: false)
        for junk in ["{}", #"{"signature":7}"#] {
            assertMalformed(junk) { try receiver.receive(Message(type: .proof, payload: Data(junk.utf8)), trusted: iMacTrusts, isBusy: false) }
        }
        // The wrong length is only a wrong signature.
        XCTAssertEqual(try receiver.receive(Message(type: .proof, payload: Data(#"{"signature":"AAAA"}"#.utf8)),
                                            trusted: iMacTrusts, isBusy: false), [.refuse(.badSignature)])
    }

    func testMessagesOutOfOrderAreMalformed() throws {
        let hello = hello(mayAsk: true)
        for type in [MessageType.proof, .frame, .decision, .welcome, .goodbye] {
            assertMalformed("\(type) first") { try receiver.receive(Message(type: type, payload: Data()), trusted: iMacTrusts, isBusy: false) }
        }
        let welcome = try receiver.receive(hello, trusted: iMacTrusts, isBusy: false)
        assertMalformed("a second hello") { try receiver.receive(hello, trusted: iMacTrusts, isBusy: false) }
        let proof = try message(in: deliver(welcome))
        XCTAssertEqual(kinds(try receiver.receive(proof, trusted: iMacTrusts, isBusy: false)).last, "ask MacBook Pro")
        assertMalformed("a proof while asking") { try receiver.receive(proof, trusted: iMacTrusts, isBusy: false) }
    }

    /// Otherwise any computer that took the iMac's name could start, or make the Mac forget the iMac.
    func testNoDecisionCountsBeforeTheProof() throws {
        trustEachOther()
        let mine = hello(mayAsk: false)
        for result in ["allowed", "waiting", "unknown", "declined", "busy", "badSignature"] {
            let decision = Message(type: .decision, payload: Data(#"{"result":"\#(result)"}"#.utf8))
            assertMalformed(result) { try sender.receive(decision, trusted: macTrusts) }
        }
        let welcome = try receiver.receive(mine, trusted: iMacTrusts, isBusy: false)
        _ = try sender.receive(message(in: [welcome[0]]), trusted: macTrusts)
        assertMalformed("after the welcome") { try sender.receive(.refusal(.unknown), trusted: macTrusts) }
    }

    func testUnknownDecisionIsMalformed() throws {
        _ = try run(mayAsk: true)
        assertMalformed("maybe") { try sender.receive(Message(type: .decision, payload: Data(#"{"result":"maybe"}"#.utf8)), trusted: macTrusts) }
    }

    // MARK: Helpers

    private func trustEachOther() {
        macTrusts.add(iMac.publicKey, name: "iMac")
        iMacTrusts.add(mac.publicKey, name: "MacBook Pro")
    }

    private func hello(mayAsk: Bool) -> Message {
        let actions = sender.begin(mayAsk: mayAsk)
        guard case .send(let message)? = actions.first, actions.count == 1 else { fatalError("no hello") }
        return message
    }

    /// Passes the messages back and forth until nobody has anything to say, and returns what each side did.
    private func run(mayAsk: Bool, isBusy: Bool = false) throws -> (onIMac: [Action], onMac: [Action]) {
        var onIMac: [Action] = [], onMac: [Action] = []
        var forIMac = [hello(mayAsk: mayAsk)]
        while !forIMac.isEmpty {
            let done = try forIMac.flatMap { try receiver.receive($0, trusted: iMacTrusts, isBusy: isBusy) }
            onIMac += done
            let answers = try deliver(done)
            onMac += answers
            // The Mac only closes the connection when it refuses.
            forIMac = answers.compactMap { if case .send(let message) = $0 { message } else { nil } }
        }
        return (onIMac, onMac)
    }

    /// Hands the iMac's messages to the Mac. A refusal travels as a decision.
    private func deliver(_ actions: [Action]) throws -> [Action] {
        try messages(in: actions).flatMap { try sender.receive($0, trusted: macTrusts) }
    }

    private func messages(in actions: [Action]) -> [Message] {
        actions.compactMap {
            switch $0 {
            case .send(let message): message
            case .refuse(let reason): .refusal(reason)
            default: nil
            }
        }
    }

    private func message(in actions: [Action]) throws -> Message {
        try XCTUnwrap(messages(in: actions).first)
    }

    private func kinds(_ actions: [Action]) -> [String] {
        actions.map { action in
            switch action {
            case .send(let message) where message.type == .decision:
                let fields = try? JSONSerialization.jsonObject(with: message.payload) as? [String: String]
                return fields?["result"] ?? "?"
            case .send(let message): return "\(message.type)"
            case .askUser(let name): return "ask \(name)"
            case .start: return "start"
            case .refuse(let reason): return "refuse \(reason)"
            }
        }
    }

    private func change(_ message: Message, _ change: (inout [String: Any]) -> Void) throws -> Message {
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: message.payload) as? [String: Any])
        change(&fields)
        return Message(type: message.type, payload: try JSONSerialization.data(withJSONObject: fields))
    }

    private func assertMalformed(_ what: String, _ body: () throws -> [Action]) {
        XCTAssertThrowsError(try body(), what) { XCTAssertEqual($0 as? WireError, .malformed, what) }
    }
}
