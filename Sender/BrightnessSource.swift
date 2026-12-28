import CableCore
import CoreGraphics
import Foundation
import IOKit

/// Reads the level of this Mac's built-in screen. It never changes it.
@MainActor
final class BrightnessSource {
    /// Why it was read.
    enum Finding: String {
        case message
        /// The look once a second, in case macOS sent no message.
        case check
    }

    /// Nil on a Mac without a lid.
    static var isLidClosed: Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    /// Called with each reading, also when nothing changed. The level is nil without a built-in screen, and with a closed lid.
    var onReading: ((Double?, Finding) -> Void)?

    private var observed: CGDirectDisplayID?
    private var timer: Timer?

    /// Reads it at once, also when it has started before, then after each message of macOS and once a second. Call `stop` before releasing it.
    func start() {
        defer { look() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        observe(nil)
        timer?.invalidate()
        timer = nil
    }

    func look() {
        guard timer != nil else { return }
        // It can come back with another number.
        let display = PanelBrightness.builtInDisplay()
        observe(display)
        onReading?(display.flatMap(PanelBrightness.level), .check)
    }

    private func observe(_ display: CGDirectDisplayID?) {
        guard display != observed else { return }
        observed.map(PanelBrightness.stopObserving)
        observed = display
        guard let display else { return }
        let isObserving = PanelBrightness.observe(display) { [weak self] level in
            MainActor.assumeIsolated {
                // A message can still be on its way after `stop`.
                guard let self, self.observed == display else { return }
                self.onReading?(level, .message)
            }
        }
        if !isObserving { log("macOS sends no messages about the brightness, so only the look once a second finds changes") }
    }
}
