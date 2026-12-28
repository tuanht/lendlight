import AppKit
import CableCore
import ScreenCaptureKit

/// Fixed, so that macOS sees the same screen in every test and never the owner's iMac.
private let testSerial: UInt32 = 0x7E57

/// Runs a test off the main thread, as `VirtualDisplay` needs, while the app runs.
/// Then ends the process with the test's result.
func runTest(_ test: @escaping @Sendable () async -> Bool) -> Never {
    // With standard output in a file, lines would otherwise appear only at the end.
    setvbuf(stdout, nil, _IOLBF, 0)
    // The screen must not stay behind if macOS never answers.
    DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
        print("FAIL: the test took longer than 60 seconds")
        exit(1)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task.detached { exit(await test() ? 0 : 1) }
    app.run()
    exit(1)
}

/// Creates the screen, changes its size and back, and releases it. Needs no permission.
@Sendable
func displayTest() async -> Bool {
    var display = VirtualDisplay(name: "iMac", serial: testSerial)
    guard let id = display?.displayID else {
        print("FAIL: macOS did not create the virtual display")
        return false
    }
    print("display \(id)")
    print("offered: \((display?.offered ?? []).map { "\($0.width) x \($0.height)" }.joined(separator: ", "))")
    print("after creation: \(state(of: id))")

    var passed = true
    for size in [DisplaySize(width: 2048, height: 1152), DisplaySizes.standard] {
        // Long enough to see macOS change the size again on its own.
        try? await Task.sleep(for: .seconds(1))
        print("before select: \(state(of: id))")
        let selected = display?.select(size) ?? false
        print("select \(size.width) x \(size.height): \(selected ? "ok" : "FAILED"), \(state(of: id))")
        passed = passed && selected
    }
    try? await Task.sleep(for: .seconds(1))
    print("before release: \(state(of: id))")

    return release(&display) && passed
}

/// Moves a red square on the screen and prints what the capture reports. Needs Screen Recording.
@Sendable
func captureTest() async -> Bool {
    guard CGPreflightScreenCaptureAccess() else {
        // Puts Lendlight on the list in System Settings and shows the dialog of macOS.
        CGRequestScreenCaptureAccess()
        print("FAIL: Screen Recording is not allowed for Lendlight. Allow it in System Settings > "
            + "Privacy & Security > Screen & System Audio Recording, then run this again.")
        return false
    }
    var display = VirtualDisplay(name: "iMac", serial: testSerial)
    guard let id = display?.displayID else {
        print("FAIL: macOS did not create the virtual display")
        return false
    }
    print("display \(id), \(state(of: id))")
    let passed = await captureMovingSquare(on: id)
    return release(&display) && passed
}

@MainActor
private func captureMovingSquare(on id: CGDirectDisplayID) async -> Bool {
    let log = CaptureLog()
    let square = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    square.isReleasedWhenClosed = false
    square.backgroundColor = .red
    square.hasShadow = false // A shadow would make the changed area larger than the square.
    square.level = .statusBar
    square.ignoresMouseEvents = true
    square.collectionBehavior = [.canJoinAllSpaces, .stationary]
    defer { square.close() }

    func place(_ step: Int) {
        // From the display's top left, in points. Old and new place never overlap.
        let x = 200 + 150 * CGFloat(step), y = 200 + 100 * CGFloat(step)
        let bounds = CGDisplayBounds(id)
        // AppKit counts upward from the bottom left of the main screen.
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        square.setFrame(CGRect(x: bounds.minX + x, y: mainHeight - bounds.minY - y - 100, width: 100, height: 100),
                        display: true)
        // Read back, so that the printed place is the true one.
        let frame = square.frame
        let scale = CGDisplayCopyDisplayMode(id).map { CGFloat($0.pixelWidth) / CGFloat($0.width) } ?? 0
        log.moved(step, to: CGRect(x: (frame.minX - bounds.minX) * scale,
                                   y: (mainHeight - frame.maxY - bounds.minY) * scale,
                                   width: frame.width * scale, height: frame.height * scale))
    }

    place(0)
    square.orderFrontRegardless()

    let capture = ScreenCapture(displayID: id)
    capture.onSample = { _, status in log.count(status) }
    capture.onFrame = log.frame
    capture.onStop = { log.stopped($0) }
    do {
        try await capture.start()
    } catch {
        print("FAIL: the capture did not start: \(error)")
        return false
    }
    try? await Task.sleep(for: .seconds(1))
    for step in 1 ... 10 {
        place(step)
        try? await Task.sleep(for: .milliseconds(500))
    }
    await capture.stop()
    return log.summary()
}

/// Prints the frames. The moves come from the main thread and the frames from the capture's queue.
private final class CaptureLog: @unchecked Sendable {
    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds
    private var old = CGRect.zero, new = CGRect.zero
    private var statuses: [SCFrameStatus: Int] = [:]
    private var failed = false

    func moved(_ step: Int, to place: CGRect) {
        lock.withLock {
            (old, new) = (step == 0 ? place : new, place)
            print("move \(step) at \(milliseconds(DispatchTime.now().uptimeNanoseconds)): "
                + "from \(text(old)) to \(text(new)) display pixels")
        }
    }

    func count(_ status: SCFrameStatus) {
        lock.withLock { statuses[status, default: 0] += 1 }
    }

    func frame(_ frame: CapturedFrame) {
        let info = ScreenCapture.info(of: frame.sample) ?? [:]
        let delivered = ScreenCapture.deliveredRects(info)?.map(text).joined(separator: " ") ?? "none"
        let contentRect = info[.contentRect].flatMap(ScreenCapture.rect).map(text) ?? "none"
        lock.withLock {
            print("""
            frame \(statuses[.complete] ?? 0) shown at \(milliseconds(frame.captureNanos))
              delivered dirty: \(delivered)
              passed on: \(frame.dirty.map { "(\($0.x), \($0.y), \($0.width) x \($0.height))" }.joined(separator: " "))
              contentRect \(contentRect), contentScale \(info[.contentScale] ?? "none"), \
            scaleFactor \(info[.scaleFactor] ?? "none"), \
            surface \(IOSurfaceGetWidth(frame.surface)) x \(IOSurfaceGetHeight(frame.surface)) pixels
              square, true place in display pixels: old \(text(old)), new \(text(new))
            """)
        }
    }

    func stopped(_ error: Error) {
        lock.withLock {
            failed = true
            print("FAIL: macOS ended the capture: \(error)")
        }
    }

    /// Returns whether frames arrived and the capture kept running.
    func summary() -> Bool {
        lock.withLock {
            let names: [(SCFrameStatus, String)] = [
                (.idle, "idle"), (.blank, "blank"), (.suspended, "suspended"), (.started, "started"), (.stopped, "stopped"),
            ]
            let complete = statuses[.complete] ?? 0
            print("\(complete) complete frames, other statuses: "
                + names.map { "\($0.1) \(statuses[$0.0] ?? 0)" }.joined(separator: ", "))
            return complete > 0 && !failed
        }
    }

    private func milliseconds(_ nanos: UInt64) -> String {
        String(format: "%.1f ms", (Double(nanos) - Double(start)) / 1_000_000)
    }

    private func text(_ rect: CGRect) -> String {
        "(\(rect.minX), \(rect.minY), \(rect.width) x \(rect.height))"
    }
}

/// Releases the screen while the app keeps running, and prints how long it takes to disappear.
private func release(_ display: inout VirtualDisplay?) -> Bool {
    guard let id = display?.displayID else { return false }
    let start = ContinuousClock.now
    display = nil
    let gone = waitForDisplays(upTo: 10) { !isOnline(id) }
    print(gone ? "display \(id) disappeared after \(ContinuousClock.now - start)"
        : "FAIL: display \(id) is still there 10 seconds after its release")
    return gone
}

private func state(of display: CGDirectDisplayID) -> String {
    guard let mode = CGDisplayCopyDisplayMode(display) else { return "no mode" }
    return "\(mode.width) x \(mode.height) points, \(mode.pixelWidth) x \(mode.pixelHeight) pixels, "
        + "\(mode.refreshRate) Hz, mirrored: \(CGDisplayIsInMirrorSet(display) == 1 ? "yes" : "no")"
}
