import CableCore
import Foundation
import Network
import os

/// One try to connect to an iMac, up to its answer.
final class ConnectionAttempt: @unchecked Sendable {
    enum Outcome {
        /// With the pixels of the iMac's panel, and the keys of this connection for `InputLine`.
        case allowed(NWConnection, Peer, panel: PixelSize, keys: SessionKeys)
        /// The iMac proved its key first.
        case refused(Reason)
        /// It may not be the iMac that it claims to be: `refusal` came without a proof of its key.
        case failed(String, refusal: Reason?)
        /// The connection ended while the iMac asked its user.
        case lostWhileAsking(String)
    }

    let receiver: FoundReceiver
    /// The iMac asks its user. Called on any thread.
    var onAsking: (() -> Void)?

    private let browser: ReceiverBrowser
    private struct State {
        var isCancelled = false, hasAsked = false
        var approval: SenderApproval?
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(_ receiver: FoundReceiver, browser: ReceiverBrowser) {
        self.receiver = receiver
        self.browser = browser
    }

    /// Closes the connection, so the question on the iMac disappears. What `run` returns doesn't count then.
    func cancel() {
        state.withLockUnchecked {
            $0.isCancelled = true
            $0.approval?.cancel()
        }
    }

    /// Waits for the answer, so it is not for the main thread. `announcedID` as in `SenderHandshake`, `mayAsk` only
    /// after a click on this Mac.
    func run(credentials: Credentials, announcedID: String?, mayAsk: Bool) -> Outcome {
        let queue = DispatchQueue(label: "dev.lendlight.sender.connection", qos: .userInteractive)
        let connection: NWConnection
        do {
            connection = try ReceiverConnection.open(to: receiver, on: queue)
            browser.connected(to: receiver, with: nil)
        } catch {
            switch error as? ReceiverConnection.Failure {
            case .refusedByMacOS(let problem): browser.connected(to: receiver, with: problem)
            case .failed(_, wasLetThrough: true): browser.connected(to: receiver, with: nil)
            default: break
            }
            return failed("cannot connect on \(receiver.interface.name) (\(error))")
        }

        let approval = SenderApproval(connection, queue: queue, credentials: credentials, announcedID: announcedID, mayAsk: mayAsk)
        approval.onWaiting = { [weak self] in
            guard let self else { return }
            self.state.withLockUnchecked { $0.hasAsked = true }
            self.onAsking?()
        }
        state.withLockUnchecked {
            $0.approval = approval
            if $0.isCancelled { approval.cancel() }
        }
        defer { state.withLockUnchecked { $0.approval = nil } }
        switch approval.run() {
        case .allowed(let peer, let panel, let keys):
            return .allowed(connection, peer, panel: panel, keys: keys)
        case .refused(let reason, by: .some):
            return .refused(reason)
        case .refused(let reason, by: nil):
            return failed("refused without a proof of who it is: \(reason)", refusal: reason)
        case .unannounced:
            return failed("another computer answered than the announced iMac")
        case .lost(let text):
            if state.withLockUnchecked({ $0.hasAsked }) { return .lostWhileAsking(text) }
            return failed("the connection ended before the iMac allowed it: \(text)")
        }
    }

    /// Another entry of Bonjour goes first next time.
    private func failed(_ text: String, refusal: Reason? = nil) -> Outcome {
        browser.failed(receiver)
        return .failed(text, refusal: refusal)
    }
}
