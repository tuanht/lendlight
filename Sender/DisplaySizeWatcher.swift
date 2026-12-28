import CableCore
import CoreGraphics
import Foundation
import os

/// Follows the size that a virtual display has in macOS, as `DisplaySizeWatch` says, from `start` to `stop`.
/// Use it on the queue that it gets.
final class DisplaySizeWatcher: @unchecked Sendable {
    /// Capture this size from now on. It can be the same as before.
    var onCapture: ((ShownSize) -> Void)?
    /// The display is new, or something happened that `DisplaySizeWatch` counts as a disturbance.
    var onDisturbed: (() -> Void)?
    /// The user picked it.
    var onSave: ((DisplaySize) -> Void)?

    /// As in `MirrorGuard`, a callback that is already on its way during `stop` finds nothing here.
    private static let watching = OSAllocatedUnfairLock(initialState: [CGDirectDisplayID: DisplaySizeWatcher]())

    /// Without a word about the display itself, because a change of another one counts too.
    private static let displaysChanged: CGDisplayReconfigurationCallBack = { _, flags, token in
        let displayID = CGDirectDisplayID(UInt(bitPattern: token))
        guard let watcher = DisplaySizeWatcher.watching.withLock({ $0[displayID] }) else { return }
        let isBeginning = flags.contains(.beginConfigurationFlag)
        watcher.queue.async { watcher.update { $0.reconfigured(isBeginning: isBeginning, at: DisplaySizeWatcher.seconds) } }
    }

    private let displayID: CGDirectDisplayID
    /// Nil after `stop`: a callback on its way still holds this object, and must not keep the display.
    private var display: VirtualDisplay?
    private let queue: DispatchQueue
    private var watch: DisplaySizeWatch
    private var next: DispatchWorkItem?
    private var token: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: UInt(displayID)) }

    /// `saved` is what the user picked for this iMac before.
    init(_ display: VirtualDisplay, saved: DisplaySize?, queue: DispatchQueue) {
        self.display = display
        displayID = display.displayID
        self.queue = queue
        watch = DisplaySizeWatch(saved: saved, offered: display.offered, at: Self.seconds)
    }

    func start() {
        Self.watching.withLock { $0[displayID] = self }
        let result = CGDisplayRegisterReconfigurationCallback(Self.displaysChanged, token)
        if result != .success { log("cannot watch the display's size, result \(result.rawValue)") }
        update { _ in }
    }

    func stop() {
        display = nil
        next?.cancel()
        CGDisplayRemoveReconfigurationCallback(Self.displaysChanged, token)
        Self.watching.withLock { $0[displayID] = nil }
    }

    func slept() {
        update { $0.slept() }
    }

    func woke() {
        update { $0.woke(at: Self.seconds) }
    }

    /// The clock of `watch`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func update(_ change: (inout DisplaySizeWatch) -> Void) {
        guard display != nil else { return }
        change(&watch)
        next?.cancel()
        guard let time = watch.nextLook else { return }
        let next = DispatchWorkItem { [weak self] in self?.look() }
        self.next = next
        queue.asyncAfter(deadline: .now() + max(time - Self.seconds, 0), execute: next)
    }

    private func look() {
        guard let display else { return }
        var commands: [DisplaySizePolicy.Command] = []
        let look = display.look
        let before = watch.disturbedAt
        update { commands = $0.looked(look, at: Self.seconds) }
        if watch.disturbedAt != before { onDisturbed?() }
        for command in commands {
            switch command {
            case .select(let size):
                log("macOS shows the display in \(look.size?.text ?? "no size"), selecting \(size.width) x \(size.height)")
                if !display.select(size) { log("macOS did not select it") }
            case .capture(let size):
                onCapture?(size)
            case .save(let size):
                log("\(size.width) x \(size.height) was picked for this iMac")
                onSave?(size)
            }
        }
    }
}

extension ShownSize {
    var text: String { "\(points.width) x \(points.height)" + (isRetina ? "" : " (\(pixels.width) x \(pixels.height) pixels)") }
}
