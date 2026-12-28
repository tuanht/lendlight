import AppKit
import CableCore

/// Gives the iMac's own screen the size of the picture while it shows, so that macOS scales it. The flag `--macos-scaling`
/// turns this on. macOS also puts the iMac's size back when the app ends, whatever the reason.
@MainActor
final class ScreenScaling {
    private var fit = ScreenFit()
    /// The last change failed, and the log says so.
    private var hasFailed = false

    /// The iMac doesn't have its own size back yet. Call `fit` again soon.
    var isRestoreDue: Bool { fit.isRestoreDue }

    /// Nil gives the iMac its own size back. Returns whether the screen has exactly the pixels of the picture now.
    func fit(_ picture: PixelSize?) -> Bool {
        guard let display = NSScreen.screens.first(where: \.isBuiltIn)?.displayID, let now = CGDisplayCopyDisplayMode(display) else {
            _ = fit.show(picture, now: nil, offered: [])
            return false
        }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }
        guard let size = fit.show(picture, now: ShownSize(now), offered: modes.map(ShownSize.init)) else {
            return picture == fit.present(ShownSize(now)).pixels
        }
        let matching = modes.filter { ShownSize($0) == size }
        guard let mode = matching.first(where: { $0.refreshRate == now.refreshRate }) ?? matching.first, change(display, to: mode) else {
            if !hasFailed { log("macOS did not change this iMac's screen to \(size.points.width) x \(size.points.height)") }
            hasFailed = true
            fit.failed()
            return picture == fit.present(ShownSize(now)).pixels
        }
        hasFailed = false
        log("this iMac's screen shows \(size.points.width) x \(size.points.height) now")
        return picture == size.pixels
    }

    private func change(_ display: CGDirectDisplayID, to mode: CGDisplayMode) -> Bool {
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(configuration, display, mode, nil) == .success else {
            CGCancelDisplayConfiguration(configuration)
            return false
        }
        return CGCompleteDisplayConfiguration(configuration, .forAppOnly) == .success
    }
}
