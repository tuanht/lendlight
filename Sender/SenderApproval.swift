import CableCore
import Foundation
import Network
import os

/// The handshake of one connection, until the iMac allows it or not.
final class SenderApproval: @unchecked Sendable {
    enum Outcome {
        /// With the pixels of the iMac's panel, and the keys of this connection for `InputLine`.
        case allowed(Peer, panel: PixelSize, keys: SessionKeys)
        /// The iMac, once it proved its key.
        case refused(Reason, by: Peer?)
        /// Another computer answered than the announced one, and learned only the content of the `hello`.
        case unannounced
        case lost(String)
    }

    /// For each answer of the iMac, but not for the one of its user.
    private static let patience = DispatchTimeInterval.seconds(5)

    /// The iMac shows its question. Called on the queue of the connection.
    var onWaiting: (() -> Void)?

    private let connection: NWConnection
    private let trusted: TrustedPeers
    private let mayAsk: Bool
    private let ended = DispatchSemaphore(value: 0)
    private let outcome = OSAllocatedUnfairLock<Outcome?>(initialState: nil)

    // Only used on `queue`, the queue of the connection.
    private let queue: DispatchQueue
    private var handshake: SenderHandshake
    private var decoder = MessageDecoder(limit: 4096)

    /// `connection` is ready. `announcedID` as in `SenderHandshake`. `mayAsk` is true only after a click on this Mac.
    init(_ connection: NWConnection, queue: DispatchQueue, credentials: Credentials, announcedID: String?, mayAsk: Bool) {
        self.connection = connection
        self.queue = queue
        self.mayAsk = mayAsk
        trusted = credentials.trusted
        handshake = SenderHandshake(identity: credentials.identity, announcedID: announcedID)
    }

    /// Returns when the iMac or its user decided, or the connection was lost. Unless it is allowed, the
    /// connection is closed then. Not for the main thread.
    func run() -> Outcome {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let error), .failed(let error): self?.finish(.lost("\(error)"))
            default: break
            }
        }
        // False when the cable is pulled, for example.
        connection.viabilityUpdateHandler = { [weak self] in
            if !$0 { self?.finish(.lost("the network can't carry it any more")) }
        }
        queue.async { [self] in
            perform(handshake.begin(mayAsk: mayAsk))
            read()
        }
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, !self.handshake.isWaitingForUser else { return }
            self.finish(.lost("no answer for 5 seconds"))
        }
        ended.wait()
        let result = outcome.withLock { $0 } ?? .lost("stopped")
        if case .allowed = result { return result }
        connection.cancel()
        return result
    }

    /// Closes the connection, so the question on the iMac disappears.
    func cancel() {
        finish(.lost("stopped"))
    }

    /// Only the first call counts.
    private func finish(_ result: Outcome) {
        let isFirst = outcome.withLock { outcome in
            guard outcome == nil else { return false }
            outcome = result
            return true
        }
        if isFirst { ended.signal() }
    }

    private var hasEnded: Bool { outcome.withLock { $0 != nil } }

    /// Takes no byte beyond the end of a message, because after the last one here the stream reads on.
    private func read() {
        guard !hasEnded else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: decoder.missing) { [weak self] data, _, isComplete, error in
            guard let self, !self.hasEnded else { return }
            do {
                for message in try data.map({ try self.decoder.append($0) }) ?? [] {
                    let wasWaiting = self.handshake.isWaitingForUser
                    self.perform(try self.handshake.receive(message, trusted: self.trusted))
                    if self.handshake.isWaitingForUser, !wasWaiting { self.onWaiting?() }
                }
            } catch is UnannouncedPeer {
                return self.finish(.unannounced)
            } catch {
                return self.finish(.lost("bad data: \(error)"))
            }
            if let error { return self.finish(.lost("\(error)")) }
            if isComplete { return self.finish(.lost("the iMac closed it")) }
            self.read()
        }
    }

    private func perform(_ actions: [Action]) {
        for action in actions {
            switch action {
            case .send(let message):
                connection.send(content: message.encoded(), completion: .idempotent)
            case .start:
                // Always there after the proof.
                if let peer = handshake.peer, let panel = handshake.panel, let keys = handshake.sessionKeys {
                    finish(.allowed(peer, panel: panel, keys: keys))
                }
            case .refuse(let reason):
                finish(.refused(reason, by: handshake.peer))
            case .askUser:
                break  // Only the iMac asks.
            }
        }
    }
}
