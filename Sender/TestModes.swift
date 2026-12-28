import AppKit
import CableCore
import os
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
    for size in [DisplaySizes.all[1], DisplaySizes.standard] {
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

private let mirrorEvents = OSAllocatedUnfairLock(
    initialState: (mirrored: ContinuousClock.Instant?.none, detached: ContinuousClock.Instant?.none))

/// Notes when a display other than the main one is mirrored and when that ends.
private let recordMirroring: CGDisplayReconfigurationCallBack = { display, flags, _ in
    guard display != CGMainDisplayID() else { return }
    if flags.contains(.mirrorFlag) { mirrorEvents.withLock { $0.mirrored = .now } }
    if flags.contains(.unMirrorFlag) { mirrorEvents.withLock { $0.detached = .now } }
}

/// Mirrors the main screen on the virtual one, as macOS can do by itself, and checks that the
/// virtual display undoes it. Needs no permission.
@Sendable
func mirrorTest() async -> Bool {
    var display = VirtualDisplay(name: "iMac", serial: testSerial)
    guard let id = display?.displayID else {
        print("FAIL: macOS did not create the virtual display")
        return false
    }
    let main = CGMainDisplayID()
    guard main != id else {
        print("FAIL: the test needs another screen as the main one")
        _ = release(&display)
        return false
    }
    let mainBefore = state(of: main)
    print("virtual display \(id): \(state(of: id))")
    print("main display \(main): \(mainBefore)")

    // The virtual display may undo it before a look at its state could show it.
    CGDisplayRegisterReconfigurationCallback(recordMirroring, nil)
    defer { CGDisplayRemoveReconfigurationCallback(recordMirroring, nil) }
    var configuration: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&configuration)
    CGConfigureDisplayMirrorOfDisplay(configuration, id, main)
    // macOS takes back .forAppOnly when the process ends, so it can't outlive the test.
    let result = CGCompleteDisplayConfiguration(configuration, .forAppOnly)
    print("mirror the main display: result \(result.rawValue)")
    let undone = waitForDisplays(upTo: 5) { mirrorEvents.withLock { $0.mirrored != nil && $0.detached != nil } }
        && CGDisplayIsInMirrorSet(id) == 0
    let events = mirrorEvents.withLock { $0 }
    if undone, let mirrored = events.mirrored, let detached = events.detached {
        print("PASS: mirrored, then detached by itself after \(detached - mirrored)")
    } else {
        print("FAIL: seen mirrored: \(events.mirrored != nil), detached by itself: \(events.detached != nil)")
    }
    let extended = display?.extend() ?? false

    try? await Task.sleep(for: .seconds(1))
    print("virtual display \(id): \(state(of: id))")
    let mainAfter = state(of: main)
    print("main display \(main): \(mainAfter)")
    return release(&display) && undone && extended && mainAfter == mainBefore
}

/// Whether Screen Recording is allowed. If not, it asks for it and says what to do.
func mayCaptureScreen() -> Bool {
    if CGPreflightScreenCaptureAccess() { return true }
    // Puts Lendlight on the list in System Settings and shows the dialog of macOS.
    CGRequestScreenCaptureAccess()
    print("FAIL: Screen Recording is not allowed for Lendlight. Allow it in System Settings > "
        + "Privacy & Security > Screen & System Audio Recording, then run this again.")
    return false
}

/// Moves a red square on the screen and checks that the capture reports its old and new place.
/// `size` such as 2048x1152 selects this size first. Needs Screen Recording.
@Sendable
func captureTest(size: String?) async -> Bool {
    guard mayCaptureScreen() else { return false }
    var display = VirtualDisplay(name: "iMac", serial: testSerial)
    guard let id = display?.displayID else {
        print("FAIL: macOS did not create the virtual display")
        return false
    }
    var passed = true
    if let size {
        let offered = display?.offered ?? []
        if let wanted = offered.first(where: { "\($0.width)x\($0.height)" == size }) {
            passed = display?.select(wanted) ?? false
            if !passed { print("FAIL: macOS refused \(size)") }
        } else {
            print("FAIL: \(size) is not one of \(offered.map { "\($0.width)x\($0.height)" }.joined(separator: ", "))")
            passed = false
        }
    }
    print("display \(id), \(state(of: id))")
    if passed {
        let covered = await captureMovingSquare(on: id)
        let ended = await stopEndsCapture(of: id)
        passed = covered && ended
    }
    if size != nil, display?.select(DisplaySizes.standard) != true {
        print("FAIL: macOS did not select the standard size again")
        passed = false
    }
    let released = release(&display)
    print(passed && released ? "PASS" : "FAIL")
    return passed && released
}

@MainActor
private func captureMovingSquare(on id: CGDirectDisplayID) async -> Bool {
    let log = CaptureLog(displaySize: CGDisplayBounds(id).size)
    let square = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    square.isReleasedWhenClosed = false
    square.backgroundColor = .red
    square.hasShadow = false // A shadow would make the changed area larger than the square.
    square.level = .statusBar
    square.ignoresMouseEvents = true
    square.collectionBehavior = [.canJoinAllSpaces, .stationary]
    defer { square.close() }

    func place(_ step: Int) {
        // From the display's top left, in points. Old and new place never overlap, and all
        // places fit on the smallest size.
        let x = 200 + 110 * CGFloat(step), y = 100 + 60 * CGFloat(step)
        let bounds = CGDisplayBounds(id)
        // AppKit counts upward from the bottom left of the main screen.
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        let time = DispatchTime.now().uptimeNanoseconds
        square.setFrame(CGRect(x: bounds.minX + x, y: mainHeight - bounds.minY - y - 100, width: 100, height: 100),
                        display: true)
        // Read back, so that the place is the true one.
        let frame = square.frame
        log.moved(step, at: time, to: CGRect(x: frame.minX - bounds.minX, y: mainHeight - frame.maxY - bounds.minY,
                                             width: frame.width, height: frame.height))
    }

    place(0)
    square.orderFrontRegardless()

    let capture = ScreenCapture(displayID: id)
    capture.onSample = { _, status in log.count(status) }
    capture.onFrame = log.frame
    capture.onStop = { log.fail("macOS ended the capture: \($0)") }
    do {
        try await capture.start()
    } catch {
        print("FAIL: the capture did not start: \(error)")
        return false
    }
    do {
        try await capture.start()
        log.fail("a second start did not throw")
    } catch ScreenCapture.Failure.alreadyStarted {
    } catch {
        log.fail("a second start threw \(error)")
    }
    try? await Task.sleep(for: .seconds(1))
    for step in 1 ... 10 {
        place(step)
        try? await Task.sleep(for: .milliseconds(500))
    }
    await capture.stop()
    return log.summary()
}

/// Stops a capture while it starts, and checks that no sample comes after that.
private func stopEndsCapture(of id: CGDirectDisplayID) async -> Bool {
    let late = OSAllocatedUnfairLock(initialState: (stopped: false, samples: 0))
    let capture = ScreenCapture(displayID: id)
    capture.onSample = { _, _ in late.withLock { if $0.stopped { $0.samples += 1 } } }
    capture.onStop = { _ in late.withLock { if $0.stopped { $0.samples += 1 } } }
    let starting = Task { try await capture.start() }
    try? await Task.sleep(for: .milliseconds(20))
    await capture.stop()
    late.withLock { $0.stopped = true }
    let result = await starting.result
    try? await Task.sleep(for: .seconds(1))
    await capture.stop()
    let samples = late.withLock { $0.samples }
    print("\(samples == 0 ? "PASS" : "FAIL"): \(samples) callbacks after a stop during start, start gave \(result)")
    return samples == 0
}

/// Prints and checks the frames. The moves come from the main thread and the frames from the
/// capture's queue.
private final class CaptureLog: @unchecked Sendable {
    private struct Move {
        let step: Int, time: UInt64
        /// In points, from the top left of the display.
        let old, new: CGRect
    }

    private struct Frame {
        let time: UInt64
        /// Empty when macOS gave no list, because then the check must not pass.
        let dirty: [PixelRect]
        let content: CGRect
        let width, height: Int
    }

    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds
    private let displaySize: CGSize
    private var moves: [Move] = []
    private var frames: [Frame] = []
    private var statuses: [SCFrameStatus: Int] = [:]
    private var failed = false

    init(displaySize: CGSize) {
        self.displaySize = displaySize
    }

    func moved(_ step: Int, at time: UInt64, to place: CGRect) {
        lock.withLock {
            moves.append(Move(step: step, time: time, old: moves.last?.new ?? place, new: place))
            print("move \(step) at \(milliseconds(time)): from \(text(moves[moves.count - 1].old)) to \(text(place)) points")
        }
    }

    func count(_ status: SCFrameStatus) {
        lock.withLock { statuses[status, default: 0] += 1 }
    }

    func fail(_ reason: String) {
        lock.withLock {
            failed = true
            print("FAIL: \(reason)")
        }
    }

    func frame(_ frame: CapturedFrame) {
        let info = ScreenCapture.info(of: frame.sample) ?? [:]
        let delivered = ScreenCapture.deliveredRects(info)
        let contentRect = info[.contentRect].flatMap(ScreenCapture.rect) ?? .zero
        let scaleFactor = (info[.scaleFactor] as? NSNumber)?.doubleValue ?? 0
        // Apple's header: contentRect is in points of the surface, and scaleFactor is pixels per point.
        let content = contentRect.applying(CGAffineTransform(scaleX: scaleFactor, y: scaleFactor))
        let width = IOSurfaceGetWidth(frame.surface), height = IOSurfaceGetHeight(frame.surface)
        lock.withLock {
            frames.append(Frame(time: frame.captureNanos, dirty: delivered == nil ? [] : frame.dirty,
                                content: content, width: width, height: height))
            var places = ""
            if let move = moves.last {
                places = "old \(text(surfacePlace(move.old, content))), new \(text(surfacePlace(move.new, content)))"
            }
            print("""
            frame \(statuses[.complete] ?? 0) shown at \(milliseconds(frame.captureNanos))
              delivered dirty: \(delivered?.map(text).joined(separator: " ") ?? "none")
              passed on: \(frame.dirty.map { "(\($0.x), \($0.y), \($0.width) x \($0.height))" }.joined(separator: " "))
              contentRect \(text(contentRect)), contentScale \(info[.contentScale] ?? "none"), \
            scaleFactor \(info[.scaleFactor] ?? "none"), surface \(width) x \(height) pixels
              picture at \(text(content)) in the surface, square in surface pixels: \(places)
            """)
        }
    }

    /// Returns whether every move was reported and nothing else failed.
    func summary() -> Bool {
        lock.withLock {
            var passed = !failed
            for (index, move) in moves.enumerated().dropFirst() {
                let end = index + 1 < moves.count ? moves[index + 1].time : .max
                let shown = frames.filter { $0.time >= move.time && $0.time < end }
                let failure = problem(of: move, in: shown)
                print("move \(move.step): \(failure.map { "FAIL, " + $0 } ?? "PASS"), \(shown.count) frames, "
                    + "\(changedShare(of: shown)) of the surface reported as changed")
                passed = passed && failure == nil
            }
            let names: [(SCFrameStatus, String)] = [
                (.idle, "idle"), (.blank, "blank"), (.suspended, "suspended"), (.started, "started"), (.stopped, "stopped"),
            ]
            print("\(statuses[.complete] ?? 0) complete frames, other statuses: "
                + names.map { "\($0.1) \(statuses[$0.0] ?? 0)" }.joined(separator: ", "))
            return passed
        }
    }

    private func problem(of move: Move, in frames: [Frame]) -> String? {
        guard let frame = frames.last else { return "no frame" }
        let surface = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        guard !frame.content.isEmpty, surface.contains(frame.content) else {
            return "contentRect times scaleFactor is not inside the surface"
        }
        let changed = pixels(of: frames)
        for (name, place) in [("old", move.old), ("new", move.new)] {
            let square = pixelRect(surfacePlace(place, frame.content))
            let wanted = TileGrid(width: frame.width, height: frame.height, tileSize: 1).tiles(touching: [square])
            guard !wanted.isEmpty, changed.contains(integersIn: wanted) else { return "\(name) place not covered" }
        }
        return nil
    }

    private func changedShare(of frames: [Frame]) -> String {
        guard let frame = frames.last else { return "0%" }
        return String(format: "%.1f%%", 100 * Double(pixels(of: frames).count) / Double(frame.width * frame.height))
    }

    /// The changed pixels of all these frames, as tiles of one pixel.
    private func pixels(of frames: [Frame]) -> IndexSet {
        guard let frame = frames.last else { return [] }
        return TileGrid(width: frame.width, height: frame.height, tileSize: 1).tiles(touching: frames.flatMap(\.dirty))
    }

    /// Where macOS puts a place of the display in the surface, whatever the scale is.
    private func surfacePlace(_ place: CGRect, _ content: CGRect) -> CGRect {
        let x = content.width / displaySize.width, y = content.height / displaySize.height
        return CGRect(x: content.minX + place.minX * x, y: content.minY + place.minY * y,
                      width: place.width * x, height: place.height * y)
    }

    /// The pixels that lie wholly inside. At a scaled size, the edges can fall between pixels.
    private func pixelRect(_ rect: CGRect) -> PixelRect {
        let x = Int(rect.minX.rounded(.up)), y = Int(rect.minY.rounded(.up))
        return PixelRect(x: x, y: y, width: Int(rect.maxX.rounded(.down)) - x, height: Int(rect.maxY.rounded(.down)) - y)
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
