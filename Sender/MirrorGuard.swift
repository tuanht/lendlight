import CableCore
import CoreGraphics
import Foundation
import os

/// Keeps a virtual display out of every mirror set, from `start` to `stop`.
///
/// macOS can mirror the screen by itself at any time, for example when it takes it for a TV, and
/// it saves that for the screen's identity numbers. This class reacts to the display events of
/// macOS and has no timer. It never touches sizes.
final class MirrorGuard: @unchecked Sendable {
    private static let log = Logger(subsystem: "dev.lendlight.sender", category: "MirrorGuard")

    /// The callback of macOS gets only a display ID and looks up the object here. So a callback
    /// that is already on its way during `stop` finds nothing, and never a freed object.
    private static let watching = OSAllocatedUnfairLock(initialState: [CGDirectDisplayID: MirrorGuard]())

    private static let displaysChanged: CGDisplayReconfigurationCallBack = { _, flags, token in
        guard !flags.contains(.beginConfigurationFlag) else { return }
        let displayID = CGDirectDisplayID(UInt(bitPattern: token))
        guard let guardian = MirrorGuard.watching.withLock({ $0[displayID] }) else { return }
        // This is the main thread, where nobody may wait for a display change.
        guardian.queue.async { guardian.detachIfMirrored() }
    }

    /// Every change to this display runs here, so that two never overlap.
    let queue = DispatchQueue(label: "dev.lendlight.sender.display")

    private let displayID: CGDirectDisplayID
    private var limit = DetachLimit() // Only used on `queue`.
    private var token: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: UInt(displayID)) }

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    func start() {
        Self.watching.withLock { $0[displayID] = self }
        let result = CGDisplayRegisterReconfigurationCallback(Self.displaysChanged, token)
        if result != .success {
            Self.log.error("cannot watch for mirroring, result \(result.rawValue)")
        }
    }

    func stop() {
        CGDisplayRemoveReconfigurationCallback(Self.displaysChanged, token)
        Self.watching.withLock { $0[displayID] = nil }
    }

    /// Takes the display out of its mirror set. Returns true when it isn't mirrored afterwards.
    /// Call it on `queue`.
    func detach() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        // 1 is mirrored. An unknown screen gives -1.
        guard CGDisplayIsInMirrorSet(displayID) == 1 else { return true }
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return false }
        CGConfigureDisplayMirrorOfDisplay(configuration, displayID, kCGNullDirectDisplay)
        for other in onlineDisplays() where CGDisplayMirrorsDisplay(other) == displayID {
            CGConfigureDisplayMirrorOfDisplay(configuration, other, kCGNullDirectDisplay)
        }
        // OpenDisplay found that macOS refuses this change with .permanently.
        let result = CGCompleteDisplayConfiguration(configuration, .forSession)
        let detached = result == .success
            && waitForDisplays(upTo: 2, until: { CGDisplayIsInMirrorSet(displayID) != 1 })
        if detached {
            Self.log.notice("display \(self.displayID) was mirrored and is detached now")
        } else {
            Self.log.error("display \(self.displayID) is still mirrored, result \(result.rawValue)")
        }
        return detached
    }

    private func detachIfMirrored() {
        guard Self.watching.withLock({ $0[displayID] === self }), CGDisplayIsInMirrorSet(displayID) == 1 else { return }
        guard limit.allowsDetach(at: ProcessInfo.processInfo.systemUptime) else {
            Self.log.error("display \(self.displayID) keeps being mirrored and is left that way")
            return
        }
        _ = detach()
    }
}
