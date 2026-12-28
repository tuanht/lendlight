import AppKit
import CableCore

/// Prints for a minute what macOS tells about this Mac's brightness and its brightness keys. It changes nothing, and lets
/// every key through. Only the keys need a permission.
@MainActor
func brightnessTest() async -> Bool {
    // Without a window, macOS would slow the timers down.
    let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Brightness test")
    defer { ProcessInfo.processInfo.endActivity(activity) }

    let result = BrightnessTestResult()
    let display = PanelBrightness.builtInDisplay()
    let hasSource = display.flatMap(PanelBrightness.level) != nil
    let source = BrightnessSource()
    source.onReading = result.read
    source.start()
    let isAutomatic = display.flatMap(PanelBrightness.isAutomatic)
    if hasSource, let level = display.flatMap(PanelBrightness.level) {
        log(String(format: "level %.4f, automatic brightness ", level) + (isAutomatic.map { $0 ? "on" : "off" } ?? "unreadable"))
    } else {
        log("no built-in screen whose level can be read")
    }

    let keys = BrightnessKeys(iMac: { nil }, withOrdinaryKeys: true)
    keys.onPress = result.pressed
    keys.onWatching = result.watching
    keys.start()
    if !AXIsProcessTrusted() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("Accessibility is not allowed for Lendlight, so the keys can't be seen yet. Allow it in System Settings > "
            + "Privacy & Security > Accessibility. The keys are watched from then on. If the minute is over, run this again.")
    }

    log("second 0: leave the MacBook alone")
    try? await Task.sleep(for: .seconds(5))
    log("second 5: cover the light sensor beside the camera for 10 seconds, without touching a key")
    result.isSensorsTurn = true
    try? await Task.sleep(for: .seconds(10))
    log("second 15: uncover it")
    try? await Task.sleep(for: .seconds(15))
    result.isSensorsTurn = false
    log("second 30: press and hold both brightness keys, on the built-in keyboard and then on any other one")
    try? await Task.sleep(for: .seconds(30))
    source.stop()
    keys.stop()
    return result.summary(hasSource: hasSource, isAutomatic: isAutomatic)
}

@MainActor
private final class BrightnessTestResult {
    /// Seconds 5 to 30, when only the light sensor should change the level.
    var isSensorsTurn = false

    private var changes = LevelChanges(level: nil)
    private var findings: [BrightnessSource.Finding: Int] = [:]
    /// The level at the start is no change.
    private var hasFirst = false
    private var sensorChanges = 0
    private var lastPress: ContinuousClock.Instant?
    private var wasWatching = false
    private var systemDefined: Set<BrightnessKeyRouter.Key> = [], ordinary: Set<BrightnessKeyRouter.Key> = []

    func read(_ level: Double?, _ finding: BrightnessSource.Finding) {
        guard let level else { return }
        guard hasFirst else { return hasFirst = changes.isNew(level) }
        guard changes.isNew(level) else { return }
        findings[finding, default: 0] += 1
        let isByKey = lastPress.map { .now - $0 < .seconds(1) } ?? false
        if isSensorsTurn, !isByKey { sensorChanges += 1 }
        log(String(format: "level %.4f, found by the ", level) + finding.rawValue + (isByKey ? ", after a key" : ""))
    }

    func pressed(_ press: BrightnessKeyPress, _ type: CGEventType, _ code: Int) {
        lastPress = .now
        let isOrdinary = type == .keyDown || type == .keyUp
        if isOrdinary { ordinary.insert(press.key) } else { systemDefined.insert(press.key) }
        log("brightness \(press.key == .up ? "up" : "down") key \(press.isRepeat ? "repeats" : press.isDown ? "down" : "up"), "
            + "event type \(type.rawValue)\(isOrdinary ? "" : ", subtype 8"), code \(code)")
    }

    func watching(_ isOn: Bool) {
        if isOn { wasWatching = true }
        log(isOn ? "watching the brightness keys" : "no longer watching the brightness keys")
    }

    func summary(hasSource: Bool, isAutomatic: Bool?) -> Bool {
        let sensorPassed = hasSource && sensorChanges > 0
        if !hasSource {
            log("FAIL: the level of the built-in screen can't be read")
        } else if sensorPassed {
            log("PASS: the level changed \(sensorChanges) times in seconds 5 to 30 without a key")
        } else if isAutomatic == false {
            log("NOT TESTED: automatic brightness is off on this Mac. Turn it on in System Settings > Displays, then run this again.")
        } else {
            log("FAIL: the level did not change in seconds 5 to 30")
        }
        log("found by messages: \(findings[.message] ?? 0), by the check once a second: \(findings[.check] ?? 0)")

        let keysPassed = systemDefined.union(ordinary).count == 2
        if keysPassed {
            log("PASS: both brightness keys were seen")
        } else if !wasWatching {
            log("NOT TESTED: the brightness keys, because "
                + (AXIsProcessTrusted() ? "macOS refused to let Lendlight watch them" : "Accessibility is not allowed"))
        } else {
            log("FAIL: not both brightness keys were seen")
        }
        log("as system-defined events: \(text(systemDefined)), as ordinary keys 144 and 145: \(text(ordinary))")
        log("only you can tell: whether the level changed because you covered the sensor, and whether you pressed the keys on every keyboard")
        log("RESULT: \(sensorPassed && keysPassed ? "PASS" : "not passed, see above")")
        return sensorPassed && keysPassed
    }

    private func text(_ keys: Set<BrightnessKeyRouter.Key>) -> String {
        let names = [(BrightnessKeyRouter.Key.up, "up"), (.down, "down")].filter { keys.contains($0.0) }.map(\.1)
        return names.isEmpty ? "none" : names.joined(separator: " and ")
    }
}
