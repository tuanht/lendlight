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
        control.giveBackNow()
        log("\(reason), so the level and the automatic setting were given back")
        if control.needsAutomaticByHand { log("FAIL: automatic brightness is still off. The next start tries again") }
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
        exit(passed ? 0 : 1)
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
    if control.hasLeftovers { log("the last run was cut off, so its level and automatic setting are given back first") }
    await withCheckedContinuation { done in control.start { done.resume() } }
    // The automatic setting may read on only a moment later.
    if control.hasLeftovers { try? await Task.sleep(for: .seconds(2)) }

    guard let display = PanelBrightness.builtInDisplay(), let level = PanelBrightness.level(display) else {
        log("FAIL: the level of the built-in screen can't be read")
        return false
    }
    let step = 1.0 / 16
    guard level >= 2 * step, level <= 1 - step else {
        log("FAIL: the level is \(text(level)), too near the end for a step both ways. Set it to the middle, then run this again.")
        return false
    }
    let wasAutomatic = PanelBrightness.isAutomatic(display)
    log("before: \(present(display))")
    if wasAutomatic == nil { log("the automatic setting can't be read, so it won't be touched") }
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
    var passed = true
    func check(_ isRight: Bool, _ what: String) {
        log("\(isRight ? "PASS" : "FAIL"): \(what)")
        passed = passed && isRight
    }

    log("in 3 seconds: one step up, one step down, and back, with 4 seconds each. Watch the iMac for visible steps or flicker.")
    try? await Task.sleep(for: .seconds(3))
    // Automatic brightness may have moved it meanwhile.
    let start = PanelBrightness.level(display) ?? level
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
    control.end()
    while !control.isIdle { try? await Task.sleep(for: .milliseconds(5)) }
    // At once, because macOS may adapt it again.
    let after = PanelBrightness.level(display)
    if following != .paused { check(isNear(after, start), "the level is back: \(text(start)) before, \(text(after)) after") }
    try? await Task.sleep(for: .seconds(2))
    check(PanelBrightness.isAutomatic(display) == wasAutomatic && !control.needsAutomaticByHand,
          "the automatic setting is back: \(text(wasAutomatic)) before, \(text(PanelBrightness.isAutomatic(display))) after")
    check(!control.wasLevelRefused, "macOS accepted every level")

    log("for \(Int(seconds)) seconds, this only prints. Turn \"Automatically adjust brightness\" off and on in System Settings, "
        + "and leave it as it was.")
    try? await Task.sleep(for: .seconds(seconds))
    log("only you can tell: whether the iMac moved without visible steps, whether the printed automatic setting followed "
        + "System Settings, and whether macOS still adapts the brightness by itself")
    log("RESULT: \(passed ? "PASS" : "FAIL")")
    return passed
}

private func isNear(_ level: Double?, _ target: Double) -> Bool {
    level.map { abs($0 - target) < 0.02 } ?? false
}

private func present(_ display: CGDirectDisplayID) -> String {
    "level \(text(PanelBrightness.level(display))), automatic \(text(PanelBrightness.isAutomatic(display)))"
}

private func text(_ level: Double?) -> String { level.map { String(format: "%.4f", $0) } ?? "unreadable" }
private func text(_ isOn: Bool?) -> String { isOn.map { $0 ? "on" : "off" } ?? "unreadable" }
