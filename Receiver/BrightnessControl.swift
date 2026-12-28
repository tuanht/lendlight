import CableCore
import CoreGraphics
import Foundation

/// Sets the brightness of the iMac's own screen, and gives back what was before. `BrightnessKeeper` decides what and when.
/// Nothing else in the app may set a level or switch automatic brightness.
final class BrightnessControl {
    private static let noteKey = "brightnessNote", offsetsKey = "brightnessOffsets"

    /// Called on `queue` with a `state` message when it changed, and once after `begin`. Set both before `start`.
    var onState: ((BrightnessMessage) -> Void)? {
        get { keeper.onState }
        set { keeper.onState = newValue }
    }

    /// Show the indicator with this level.
    var onShow: ((Double) -> Void)? {
        get { keeper.onShow }
        set { keeper.onShow = newValue }
    }

    /// Whether automatic brightness should be on again, but macOS didn't do it. Called on `queue` when that changed.
    var onNeedsAutomaticByHand: ((Bool) -> Void)?

    /// The last run ended without giving everything back.
    let hasLeftovers: Bool

    private let queue: DispatchQueue
    private let keeper: BrightnessKeeper
    private let timer: DispatchSourceTimer
    /// The public key of the connected Mac, to save its offset.
    private var sender: Data?
    private var savedOffset = 0.0
    private var isReady: (() -> Void)?
    private var neededAutomaticByHand = false
    /// Without a window, macOS would slow the timer down.
    private var activity: NSObjectProtocol?

    /// Call everything on `queue`. With `refusesSwitch`, turning automatic brightness off fails, for tests.
    init(queue: DispatchQueue, refusesSwitch: Bool = false) {
        self.queue = queue
        let note = BrightnessNote(stored: UserDefaults.standard.object(forKey: Self.noteKey))
        hasLeftovers = note != BrightnessNote()
        keeper = BrightnessKeeper(panel: BuiltInPanel(refusesSwitch: refusesSwitch), note: note, write: Self.write)
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            keeper.tick(at: Self.now)
            update()
        }
        timer.activate()
    }

    /// Gives back what the last run left behind, and calls `isReady` after the first try. Let no Mac in before.
    func start(isReady: @escaping () -> Void) {
        self.isReady = isReady
        keeper.start(at: Self.now)
        update()
    }

    /// Automatic brightness should be on again, but macOS didn't do it.
    var needsAutomaticByHand: Bool { keeper.needsAutomaticByHand }
    var wasLevelRefused: Bool { keeper.wasLevelRefused }
    /// The newest `state` message.
    var state: BrightnessMessage { keeper.state }
    /// What the iMac still has to get back.
    var note: BrightnessNote { keeper.note }
    /// The first try to give the level back is over.
    var isIdle: Bool { keeper.isReady }

    /// A Mac is connected. Without its key, its offset starts at 0 and isn't saved.
    func begin(sender: Data?) {
        // The one before ends first, under its own key.
        end()
        self.sender = sender
        savedOffset = sender.map { Self.offsets[$0] } ?? 0
        keeper.begin(offset: savedOffset, at: Self.now)
        update()
    }

    /// Takes `source`, `noSource` and `step`.
    func receive(_ message: BrightnessMessage) {
        keeper.receive(message, at: Self.now)
        update()
    }

    /// The Mac is gone for good.
    func end() {
        keeper.end(at: Self.now)
        sender = nil
        update()
    }

    /// The app quits, so there is no time for easing. It takes up to 0.4 seconds if macOS refuses, and usually none.
    func giveBackNow() {
        keeper.giveBackNow { usleep(20_000) }
        timer.cancel()
    }

    private func update() {
        // It can change without a command, so look after everything.
        if let sender, savedOffset != keeper.offset {
            savedOffset = keeper.offset
            var offsets = Self.offsets
            offsets[sender] = savedOffset
            UserDefaults.standard.set(offsets.stored, forKey: Self.offsetsKey)
        }
        if let next = keeper.nextTime(after: Self.now) {
            timer.schedule(deadline: .now() + max(0, next - Self.now), leeway: .milliseconds(1))
            if activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Brightness")
            }
        } else {
            timer.schedule(deadline: .distantFuture)
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
        }
        if neededAutomaticByHand != keeper.needsAutomaticByHand {
            neededAutomaticByHand.toggle()
            onNeedsAutomaticByHand?(neededAutomaticByHand)
        }
        guard keeper.isReady, let isReady else { return }
        self.isReady = nil
        isReady()
    }

    private static var offsets: SavedOffsets {
        SavedOffsets(stored: UserDefaults.standard.object(forKey: offsetsKey))
    }

    private static func write(_ note: BrightnessNote) {
        if let stored = note.stored {
            UserDefaults.standard.set(stored, forKey: noteKey)
        } else {
            UserDefaults.standard.removeObject(forKey: noteKey)
        }
        // Otherwise it could still be in this process only when the app crashes.
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    }

    private static var now: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}

/// macOS may give the screen another number while the app runs, so it is looked up each time.
private final class BuiltInPanel: BrightnessPanel {
    private let refusesSwitch: Bool
    private var display: CGDirectDisplayID? { PanelBrightness.builtInDisplay() }

    init(refusesSwitch: Bool) {
        self.refusesSwitch = refusesSwitch
    }

    var level: Double? { display.flatMap(PanelBrightness.level) }
    var isAutomatic: Bool? { display.flatMap(PanelBrightness.isAutomatic) }
    var isAsleep: Bool { display.map { CGDisplayIsAsleep($0) != 0 } ?? true }

    func setLevel(_ level: Double) -> Bool {
        display.map { PanelBrightness.setLevel(level, $0) } ?? false
    }

    func setAutomatic(_ on: Bool) -> Bool {
        if refusesSwitch, !on { return false }
        return display.map { PanelBrightness.setAutomatic(on, $0) } ?? false
    }
}
