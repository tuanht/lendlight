import AppKit
import CableCore
import IOKit.pwr_mgt
import os

/// The calls to macOS that `InputPlayer` needs, so that a test can stand in for them.
struct PlayerSystem {
    /// Whether macOS lets this app post input. Called on any thread, and never asks the user.
    var isAllowed: () -> Bool
    var pointer: () -> CGPoint?
    var screens: () -> (all: [CGRect], main: CGRect)
    /// What macOS reports as down now.
    var isKeyDown: (CGKeyCode) -> Bool
    var isButtonDown: (CGMouseButton) -> Bool
    var post: (CGEvent) -> Void
    /// Somebody uses this iMac. Also wakes its screen.
    var declareUse: () -> Void
    /// Saves whether a Mac is in control, for the next start of the app. See `InputPlayer.wasCutOff`.
    var saveControl: (Bool) -> Void
    /// Saves which gesture is open, and with nil that none is. See `InputPlayer.openGesture`.
    var saveGesture: (GestureKind?) -> Void
    /// Shows macOS's question about that permission, or its page in System Settings.
    var askForPermission: () -> Void
}

extension PlayerSystem {
    static var real: PlayerSystem {
        var use = IOPMAssertionID(0)
        return PlayerSystem(
            isAllowed: AXIsProcessTrusted,
            pointer: { CGEvent(source: nil)?.location },
            screens: {
                var displays = [CGDirectDisplayID](repeating: 0, count: 16)
                var count: UInt32 = 0
                guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return ([], .zero) }
                return (displays.prefix(Int(count)).map(CGDisplayBounds), CGDisplayBounds(CGMainDisplayID()))
            },
            isKeyDown: { CGEventSource.keyState(.combinedSessionState, key: $0) },
            isButtonDown: { CGEventSource.buttonState(.combinedSessionState, button: $0) },
            // GlassPad and InstantSpaceSwitcher post the Dock's swipes at the second place, and GlassPad a pinch at the first.
            post: { $0.post(tap: $0.type.rawValue == GestureFields.dockSwipe ? .cgSessionEventTap : .cghidEventTap) },
            declareUse: {
                IOPMAssertionDeclareUserActivity("A Mac controls this iMac" as CFString, kIOPMUserActiveLocal, &use)
            },
            saveControl: { InputPlayer.wasCutOff = $0 },
            saveGesture: { InputPlayer.openGesture = $0 },
            askForPermission: { DispatchQueue.main.async { Permission.accessibility.request() } })
    }
}

/// Plays the keyboard and trackpad of the Mac on this iMac, on a thread of its own. `InputPlayback` decides what to play.
/// All calls work from any thread and return at once.
final class InputPlayer: @unchecked Sendable {
    /// It is a state of the iMac's own keyboard and no key that could be stuck.
    private static let capsLock: UInt16 = 57
    /// The Mac waits for no answer that long, so this many packets come only from something that isn't Lendlight.
    private static let mostWaiting = 2000

    /// The app ended while a Mac was in control, so keys and buttons can still be down for macOS.
    static var wasCutOff: Bool {
        get { UserDefaults.standard.bool(forKey: "isControlled") }
        set {
            if newValue {
                UserDefaults.standard.set(true, forKey: "isControlled")
            } else {
                UserDefaults.standard.removeObject(forKey: "isControlled")
            }
        }
    }

    /// The app ended while this gesture was open, so the desktop can still be between two spaces.
    static var openGesture: GestureKind? {
        get { (UserDefaults.standard.object(forKey: "openGesture") as? Int).flatMap(UInt8.init(exactly:)).flatMap(GestureKind.init) }
        set {
            if let newValue {
                UserDefaults.standard.set(Int(newValue.rawValue), forKey: "openGesture")
            } else {
                UserDefaults.standard.removeObject(forKey: "openGesture")
            }
        }
    }

    /// A Mac took control, or it is over. Called on a thread of its own. Set it before the first call.
    var onControlled: ((Bool) -> Void)?

    private let system: PlayerSystem
    private let recorder: InputRecorder?
    private let thread = LoopThread(name: "dev.lendlight.receiver.input")

    /// macOS may take a while for some calls, and the next event must not wait for them.
    private let queue = DispatchQueue(label: "dev.lendlight.receiver.input.use")
    /// How many packets `thread` still has to play.
    private let waiting = OSAllocatedUnfairLock(initialState: 0)

    // Only used on `thread`.
    private var playback = InputPlayback()
    private var answer: ((InputEvent, UInt64) -> Void)?
    private var source: CGEventSource?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var ticks = 0
    /// The mark of the last run counts, so that it doesn't outlive the first time of control.
    private var savedGesture = InputPlayer.openGesture

    init(system: PlayerSystem = .real, recorder: InputRecorder? = nil) {
        self.system = system
        self.recorder = recorder
        thread.perform { [self] in
            source = CGEventSource(stateID: .hidSystemState)
            // Otherwise macOS holds back the iMac's own mouse and keyboard for a moment after each event.
            source?.localEventsSuppressionInterval = 0
        }
    }

    deinit { thread.stop() }

    var isAllowed: Bool { system.isAllowed() }
    func askForPermission() { system.askForPermission() }

    /// A Mac may control this iMac from now on. `answer` gets the events for it, with their time.
    func start(answer: @escaping (InputEvent, UInt64) -> Void) {
        thread.perform { [self] in
            perform(playback.end(pointer: pointer))
            self.answer = answer
            update()
        }
    }

    /// Nobody may control it any more. Lets go of everything that is held down.
    func stop() {
        thread.perform { [self] in
            perform(playback.end(pointer: pointer))
            answer = nil
            update()
        }
    }

    /// `time` is when the packet arrived. Returns false when too many wait already. Then close the connection.
    func play(_ packet: InputPacket, at time: UInt64) -> Bool {
        let hasRoom = waiting.withLock { count in
            guard count < Self.mostWaiting else { return false }
            count += 1
            return true
        }
        guard hasRoom else { return false }
        thread.perform { [self] in
            waiting.withLock { $0 -= 1 }
            // It was on its way when control ended.
            guard answer != nil else { return }
            if case .enter = packet.event { useScreens() }
            let drift = playback.drift
            guard let actions = playback.receive(packet.event, pointer: pointer, at: LoopThread.seconds) else { return }
            perform(actions)
            let posted = Self.nanos
            answer?(.played(sequence: packet.sequence), posted)
            recorder?.played(packet, drift: CGVector(dx: playback.drift.dx - drift.dx, dy: playback.drift.dy - drift.dy),
                             arrived: time, posted: posted)
            update()
        }
        return true
    }

    /// Lets go of every key and button that macOS reports as down, and cancels a gesture that was open. Call it after a start with `wasCutOff`.
    func releaseLeftovers() {
        thread.perform { [self] in
            guard system.isAllowed() else { return }
            for code in KeyMap.keyCodes where code != Self.capsLock && system.isKeyDown(code) {
                post(Played(.key(code, isDown: false, isRepeat: false), flags: 0))
            }
            for number in 0 ..< UInt8(32) {
                guard let button = CGMouseButton(rawValue: UInt32(number)), system.isButtonDown(button) else { continue }
                post(Played(.button(number, isDown: false, clickCount: 1, at: pointer), flags: 0))
            }
            if let kind = Self.openGesture {
                savedGesture = nil
                // How far a swipe had come isn't saved, because that would be a write for each step.
                play(GestureStep(kind: kind, phase: .cancelled, amount: 0, velocityX: 0, velocityY: 0), at: pointer, 0)
                queue.async { self.system.saveGesture(nil) }
            }
            queue.async { self.system.saveControl(false) }
        }
    }

    // MARK: On `thread`

    private static var nanos: UInt64 { DispatchTime.now().uptimeNanoseconds }

    private var pointer: CGPoint { system.pointer() ?? .zero }

    private func useScreens() {
        let (all, main) = system.screens()
        playback.use(screens: all, main: main)
    }

    private func perform(_ actions: [InputPlayback.Action]) {
        for action in actions {
            switch action {
            case .post(let played): post(played)
            case .gesture(let step, let place, let flags): play(step, at: place, flags)
            case .answer(let event): answer?(event, Self.nanos)
            case .declareUse: queue.async(execute: system.declareUse)
            }
        }
    }

    private func post(_ played: Played) {
        played.event(from: source).map(system.post)
    }

    private func play(_ step: GestureStep, at place: CGPoint, _ flags: UInt64) {
        let events = GestureEvent.make(step)
        for event in events ?? [] {
            event.location = place
            event.flags = CGEventFlags(rawValue: flags)
            system.post(event)
        }
        recorder?.gestured(step, isPlayed: events != nil)
    }

    /// Keeps the timer and macOS's full speed only while a Mac is in control.
    private func update() {
        let isControlled = playback.isControlled, openGesture = playback.openGesture
        if openGesture != savedGesture {
            savedGesture = openGesture
            queue.async { self.system.saveGesture(openGesture) }
        }
        guard isControlled != (timer != nil) else { return }
        queue.async { self.system.saveControl(isControlled) }
        onControlled?(isControlled)
        if playback.isControlled {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                             reason: "A Mac controls this iMac")
            timer = thread.every(InputDefaults.aliveEvery / 2) { [weak self] in self?.tick() }
            recorder?.began()
        } else {
            timer?.invalidate()
            timer = nil
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
            recorder?.ended()
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 20 == 0 { useScreens() }
        let drift = playback.drift
        perform(playback.tick(pointer: pointer, at: LoopThread.seconds))
        recorder?.drifted(CGVector(dx: playback.drift.dx - drift.dx, dy: playback.drift.dy - drift.dy))
        update()
    }
}

/// Hears what was played, on the thread of `InputPlayer`. Only for a test.
protocol InputRecorder: AnyObject {
    func began()
    /// `drift` is how far the pointer had gone by itself since the last call.
    func played(_ packet: InputPacket, drift: CGVector, arrived: UInt64, posted: UInt64)
    func drifted(_ drift: CGVector)
    /// Also for a step that ends an open gesture without the Mac.
    func gestured(_ step: GestureStep, isPlayed: Bool)
    func ended()
}
