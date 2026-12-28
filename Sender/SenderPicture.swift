import AppKit
import CableCore
import os
import ScreenCaptureKit

/// The virtual display and the capture of it. Carries out what `ConnectionPolicy` wants for them, one after the other,
/// on a queue of its own, because the virtual display makes its caller wait.
final class SenderPicture: @unchecked Sendable {
    enum Problem {
        /// The user stopped the capture in the menu bar controls of macOS.
        case stoppedByUser
        case failed
    }

    /// macOS remembers the place and size of the screen by it. Later each iMac gets its own.
    private static let serial: UInt32 = 1

    /// The picture ended by itself, and the iMac shows its own desktop. Set it before the first call.
    var onProblem: ((Problem) -> Void)?

    private let options: StreamSender.Options
    private let showsPattern: Bool
    private let queue = DispatchQueue(label: "dev.lendlight.sender.picture", qos: .userInitiated)

    // Only used on `queue`.
    private var display: VirtualDisplay?
    private var pattern: PatternWindow?
    /// The connection that has the picture, or was last told that it gets none.
    private var channel: SenderChannel?
    private var stream: StreamSender?
    private var removal: DispatchWorkItem?

    init(_ options: StreamSender.Options, showsPattern: Bool) {
        self.options = options
        self.showsPattern = showsPattern
    }

    /// Shows the picture on the iMac. Does nothing when it is already there.
    func show(on channel: SenderChannel) {
        queue.async { [self] in
            guard !channel.hasEnded, stream == nil || self.channel !== channel else { return }
            endStream()
            keepDisplay()
            guard prepareDisplay(), let display else {
                hide(on: channel)
                onProblem?(.failed)
                return
            }
            // Creating the display takes a while.
            guard !channel.hasEnded else { return }
            self.channel = channel
            channel.transmit(Message(type: .mode, payload: ModeMessage.display.encoded()))
            let stream = StreamSender(channel, display: display.displayID, options: options)
            stream.onCaptureEnd = { [weak self, weak stream] error in
                self?.queue.async { if let stream { self?.captureEnded(error, of: stream) } }
            }
            self.stream = stream
            stream.start()
        }
    }

    /// Lets the iMac show its own desktop.
    func showNothing(on channel: SenderChannel) {
        queue.async { self.hide(on: channel) }
    }

    /// The connection is over. The display stays until `removeDisplay`.
    func connectionEnded() {
        queue.async { [self] in
            endStream()
            channel = nil
        }
    }

    func removeDisplay(after time: TimeInterval) {
        queue.async { [self] in
            keepDisplay()
            guard time > 0 else { return removeDisplay() }
            let removal = DispatchWorkItem { [weak self] in
                guard let self, self.display != nil else { return }
                log(String(format: "no connection for %.0f seconds", time))
                self.removeDisplay()
            }
            self.removal = removal
            queue.asyncAfter(deadline: .now() + time, execute: removal)
        }
    }

    /// Calls off a removal that waits for its time.
    func keepDisplayForNow() {
        queue.async { self.keepDisplay() }
    }

    /// Calls `done` when the virtual display is gone.
    func end(done: @escaping () -> Void) {
        queue.async { [self] in
            keepDisplay()
            removeDisplay()
            done()
        }
    }

    // MARK: On `queue`

    private func keepDisplay() {
        removal?.cancel()
        removal = nil
    }

    private func hide(on channel: SenderChannel) {
        guard self.channel !== channel || stream != nil else { return }
        self.channel = channel
        endStream()
        channel.transmit(Message(type: .mode, payload: ModeMessage.idle.encoded()))
    }

    private func endStream() {
        stream?.stop()
        stream = nil
    }

    private func captureEnded(_ error: Error, of stream: StreamSender) {
        guard stream === self.stream, let channel, let display else { return }
        log("macOS ended the capture: \(error)")
        if (error as? SCStreamError)?.code == .userStopped {
            hide(on: channel)
            onProblem?(.stoppedByUser)
        } else if CGDisplayIsAsleep(display.displayID) != 0 {
            // Not a failure. A new connection starts a new capture.
            channel.end("the display sleeps")
        } else {
            hide(on: channel)
            onProblem?(.failed)
        }
    }

    private func prepareDisplay() -> Bool {
        if display == nil {
            display = VirtualDisplay(name: "iMac", serial: Self.serial)
            guard let display else {
                log("macOS did not create the virtual display")
                return false
            }
            log("virtual display \(display.displayID) created")
        }
        if showsPattern, pattern == nil, let id = display?.displayID {
            // AppKit learns of a new display a little later than Core Graphics.
            for _ in 0 ..< 20 where pattern == nil {
                pattern = DispatchQueue.main.sync { PatternWindow(on: id) }
                if pattern == nil { usleep(100_000) }
            }
            if pattern == nil { log("cannot show the pattern on display \(id)") }
        }
        return true
    }

    private func removeDisplay() {
        // The capture would otherwise fail, and the iMac would keep the last picture meanwhile.
        if stream != nil, let channel { hide(on: channel) }
        if let pattern { DispatchQueue.main.sync { pattern.close() } }
        pattern = nil
        guard let id = display?.displayID else { return }
        display = nil
        log(waitForDisplays(upTo: 10) { !isOnline(id) } ? "virtual display \(id) removed"
            : "virtual display \(id) is still there")
    }
}
