import CableCore
import CoreGraphics
import Foundation

/// Watches the level of this Mac's built-in screen. It never changes it.
@MainActor
final class BrightnessSource {
    /// How a change was found.
    enum Finding: String {
        case message
        /// The check once a second, in case macOS sent no message.
        case check
    }

    var onChange: ((Double, Finding) -> Void)?

    private var display: CGDirectDisplayID?
    private var changes = LevelChanges(level: nil)
    private var timer: Timer?

    /// Returns false without a built-in screen whose level can be read. Call `stop` before releasing it.
    func start() -> Bool {
        guard timer == nil, let display = PanelBrightness.builtInDisplay(), let level = PanelBrightness.level(display) else { return false }
        self.display = display
        changes = LevelChanges(level: level)
        if !PanelBrightness.observe(display, { [weak self] level in
            MainActor.assumeIsolated { self?.found(level, by: .message) }
        }) { log("macOS sends no messages about the brightness, so only the check finds changes") }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let level = PanelBrightness.level(display) { self?.found(level, by: .check) }
            }
        }
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return true
    }

    func stop() {
        display.map(PanelBrightness.stopObserving)
        display = nil
        timer?.invalidate()
        timer = nil
    }

    private func found(_ level: Double, by finding: Finding) {
        // A message can still be on its way after `stop`.
        guard display != nil, changes.isNew(level) else { return }
        onChange?(level, finding)
    }
}
