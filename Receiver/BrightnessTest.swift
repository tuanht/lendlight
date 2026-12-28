import AppKit
import CableCore

/// Moves the iMac's brightness one step up and down through `BrightnessControl`, as a following Mac would, and gives it back.
/// Then it only prints for `seconds`. It opens no connection, and ends the process with the test's result.
func runBrightnessTest(watching seconds: Double) -> Never {
    // A closed terminal or remote login would otherwise end the process at the next line, before anything is given back.
    signal(SIGPIPE, SIG_IGN)
    guard isOnlyBrightnessTest() else {
        log("FAIL: another brightness test is running")
        exit(1)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // Without a window, macOS would slow the timers down.
    let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical],
                                                         reason: "Brightness test")
    let control = BrightnessControl(queue: .main)
    let stop: (String) -> Void = { reason in
        let owed = control.note
        control.giveBackNow()
        guard owed != BrightnessNote() else { return log("\(reason), with nothing to give back") }
        log("\(reason), so the level and the automatic setting are given back now")
        _ = (checkLevel(owed), checkAutomatic(owed))
        if control.note != BrightnessNote() { log("the next --brightness-test tries again") }
    }
    var signals = onStopSignals {
        stop("stopped")
        exit(1)
    }
    signal(SIGHUP, SIG_IGN)
    let hangup = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .main)
    hangup.setEventHandler {
        stop("the terminal is gone")
        exit(1)
    }
    hangup.resume()
    signals.append(hangup)
    let quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
        stop("macOS ends the app")
    }
    Task { @MainActor in
        let passed = await brightnessTest(control, watching: seconds)
        control.giveBackNow()
        let isDone = control.note == BrightnessNote()
        if !isDone { log("FAIL: not everything was given back. The next --brightness-test tries again") }
        log("RESULT: \(passed && isDone ? "PASS" : "not passed, see above")")
        exit(passed && isDone ? 0 : 1)
    }
    withExtendedLifetime((activity, signals, quitting)) { app.run() }
    exit(1)
}

/// Two at once would take each other's levels for the iMac's own.
private func isOnlyBrightnessTest() -> Bool {
    let path = NSTemporaryDirectory() + "dev.lendlight.receiver.brightness-test"
    // Stays open, and with it the lock, until the process ends in any way.
    let file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    return file >= 0 && flock(file, LOCK_EX | LOCK_NB) == 0
}

@MainActor
private func brightnessTest(_ control: BrightnessControl, watching seconds: Double) async -> Bool {
    var passed = true
    if control.hasLeftovers {
        log("the last run was cut off, so its level and automatic setting are given back first")
        let owed = control.note
        await withCheckedContinuation { done in control.start { done.resume() } }
        // At once, because macOS may adapt it again.
        passed = checkLevel(owed)
        // The automatic setting may read on only a moment later.
        try? await Task.sleep(for: .seconds(2))
        passed = checkAutomatic(owed) && passed
    }

    guard let display = PanelBrightness.builtInDisplay(), let level = PanelBrightness.level(display) else {
        log("FAIL: the level of the built-in screen can't be read")
        return false
    }
    guard isInMiddle(level) else { return false }
    log("before: \(present(display))")
    if PanelBrightness.isAutomatic(display) == nil { log("the automatic setting can't be read, so it won't be touched") }
    let printing = Task { @MainActor in
        while !Task.isCancelled {
            log(present(display))
            try? await Task.sleep(for: .seconds(1))
        }
    }
    defer { printing.cancel() }

    var following = BrightnessMessage.Following.none
    control.onState = { message in
        guard case .state(let automatic, let new) = message else { return }
        following = new
        log("state: automatic \(automatic.rawValue), following \(new.rawValue)")
    }
    func check(_ isRight: Bool, _ what: String) {
        log("\(isRight ? "PASS" : "FAIL"): \(what)")
        passed = passed && isRight
    }

    log("in 3 seconds: one step up, one step down, and back, with 4 seconds each. Watch the iMac for visible steps or flicker.")
    try? await Task.sleep(for: .seconds(3))
    // Automatic brightness may have moved it meanwhile.
    let start = PanelBrightness.level(display) ?? level
    guard isInMiddle(start) else { return false }
    let wasAutomatic = PanelBrightness.isAutomatic(display)
    let step = brightnessStep
    control.begin(sender: nil)
    for (name, target) in [("one step up", start + step), ("one step down", start - step), ("back", start)] {
        log("easing \(name), to \(text(target))")
        control.receive(.source(level: target, byKey: false))
        try? await Task.sleep(for: .seconds(4))
        if following == .failed {
            check(false, "automatic brightness could not be switched off")
            break
        }
        if following == .paused {
            check(false, "automatic brightness was turned on during the test")
            break
        }
        let reached = PanelBrightness.level(display)
        check(isNear(reached, target), "\(name) reads \(text(reached))")
        if wasAutomatic != nil { check(PanelBrightness.isAutomatic(display) == false, "automatic brightness is off meanwhile") }
    }

    log("giving the level and the automatic setting back")
    let owed = control.note, wasPaused = following == .paused
    control.end()
    while !control.isIdle { try? await Task.sleep(for: .milliseconds(5)) }
    if wasPaused {
        // The user took over, so there is nothing to compare.
        try? await Task.sleep(for: .seconds(2))
    } else {
        // After a failed switch, nothing was changed and nothing noted.
        let before = owed.saved == nil ? BrightnessNote(saved: .init(level: start, isAutomatic: wasAutomatic)) : owed
        // At once, because macOS may adapt it again.
        passed = checkLevel(before) && passed
        try? await Task.sleep(for: .seconds(2))
        passed = checkAutomatic(before) && passed
    }
    check(!control.wasLevelRefused, "macOS accepted every level")

    log("for \(Int(seconds)) seconds, this only prints. Turn \"Automatically adjust brightness\" off and on in System Settings, "
        + "and leave it as it was.")
    try? await Task.sleep(for: .seconds(seconds))
    log("only you can tell: whether the iMac moved without visible steps, whether the printed automatic setting followed "
        + "System Settings, and whether macOS still adapts the brightness by itself")
    return passed
}

private let brightnessStep = 1.0 / 16

/// Whether there is room for a step both ways, above the lowest level that Lendlight sets.
private func isInMiddle(_ level: Double) -> Bool {
    if level >= 2 * brightnessStep, level <= 1 - brightnessStep { return true }
    log("NOT TESTED: the level is \(text(level)), too near the end for a step both ways. Set it to the middle, then run this again.")
    return false
}

/// Compares the screen with what was noted before anything was changed. Only true if it could be read and is right.
private func checkLevel(_ owed: BrightnessNote) -> Bool {
    let present = PanelBrightness.builtInDisplay().flatMap(PanelBrightness.level)
    guard let saved = owed.saved?.level else {
        // Only the automatic setting was still missing.
        if owed.saved == nil, owed.owesAutomatic { return true }
        log("NOT TESTED: the level before is unknown, now it is \(text(present))")
        return false
    }
    let isBack = isNear(present, saved)
    log("\(isBack ? "PASS" : "FAIL"): the level is \(isBack ? "" : "not ")back: \(text(saved)) before, \(text(present)) now")
    return isBack
}

private func checkAutomatic(_ owed: BrightnessNote) -> Bool {
    let present = PanelBrightness.builtInDisplay().flatMap(PanelBrightness.isAutomatic)
    guard let saved = owed.owesAutomatic ? true : owed.saved?.isAutomatic, let present else {
        log("NOT TESTED: the automatic setting before is \(text(owed.saved?.isAutomatic)), now it is \(text(present)). "
            + "Look at it in System Settings")
        return false
    }
    let isBack = present == saved
    log("\(isBack ? "PASS" : "FAIL"): the automatic setting is \(isBack ? "" : "not ")back: \(text(saved)) before, \(text(present)) now")
    return isBack
}

private func isNear(_ level: Double?, _ target: Double) -> Bool {
    level.map { abs($0 - target) < 0.02 } ?? false
}

private func present(_ display: CGDirectDisplayID) -> String {
    "level \(text(PanelBrightness.level(display))), automatic \(text(PanelBrightness.isAutomatic(display)))"
}

private func text(_ level: Double?) -> String { level.map { String(format: "%.4f", $0) } ?? "unknown" }
private func text(_ isOn: Bool?) -> String { isOn.map { $0 ? "on" : "off" } ?? "unknown" }
