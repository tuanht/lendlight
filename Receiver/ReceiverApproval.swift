import CableCore
import Foundation
import IOKit.pwr_mgt

/// The handshake of one connection, with the question to the user. Use it on `queue` only.
final class ReceiverApproval: @unchecked Sendable {
    enum Outcome {
        /// With the keys of this connection for `InputLine`.
        case allowed(Peer, SessionKeys)
        /// The Mac, once it proved its key.
        case refused(Reason, by: Peer?)
    }

    /// The question is on the screen.
    private(set) var isAsking = false

    private var handshake: ReceiverHandshake
    private let queue: DispatchQueue
    /// Whether the user declined this public key a moment ago.
    private let wasJustDeclined: (Data) -> Bool
    private let send: (Message) -> Void
    private let finished: (Outcome) -> Void

    // Only used on the main thread.
    private var window: ApprovalWindow?
    private var isWithdrawn = false

    /// `finished` is called once, on `queue`, unless `receive` throws or `withdraw` comes first.
    /// The message for a refusal was sent then.
    init(identity: Identity, queue: DispatchQueue, wasJustDeclined: @escaping (Data) -> Bool,
         send: @escaping (Message) -> Void, finished: @escaping (Outcome) -> Void) {
        handshake = ReceiverHandshake(identity: identity, width: PictureView.panel.width, height: PictureView.panel.height)
        self.queue = queue
        self.wasJustDeclined = wasJustDeclined
        self.send = send
        self.finished = finished
    }

    func receive(_ message: Message, trusted: TrustedPeers, isBusy: Bool) throws {
        perform(try handshake.receive(message, trusted: trusted, isBusy: isBusy))
    }

    /// The connection ended. Takes the question off the screen, and an answer no longer counts.
    func withdraw() {
        isAsking = false
        DispatchQueue.main.async { [self] in
            isWithdrawn = true
            window?.withdraw()
            window = nil
        }
    }

    private func perform(_ actions: [Action]) {
        for action in actions {
            switch action {
            case .send(let message):
                send(message)
            case .askUser(let name):
                if let peer = handshake.peer, wasJustDeclined(peer.publicKey) {
                    log("not asking again so soon")
                    return perform(handshake.answer(allowed: false))
                }
                isAsking = true
                log("asking the user")
                DispatchQueue.main.async { self.ask(.display(name: name)) }
            case .start:
                isAsking = false
                // Always there after the proof.
                if let peer = handshake.peer, let keys = handshake.sessionKeys { finished(.allowed(peer, keys)) }
            case .refuse(let reason):
                isAsking = false
                send(.refusal(reason))
                finished(.refused(reason, by: handshake.peer))
            }
        }
    }

    @MainActor
    private func ask(_ question: ApprovalQuestion) {
        guard !isWithdrawn else { return }
        wakeScreen()
        let window = ApprovalWindow(question) { [weak self] isAllowed in
            guard let self else { return }
            self.window = nil
            self.queue.async {
                // The connection may have ended since the click.
                guard self.isAsking else { return }
                self.perform(self.handshake.answer(allowed: isAllowed))
            }
        }
        self.window = window
        window.show()
    }

    private func wakeScreen() {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity("A Mac asks to use this iMac" as CFString, kIOPMUserActiveLocal, &id)
        if result != kIOReturnSuccess { log("cannot wake the screen (\(result))") }
    }
}
