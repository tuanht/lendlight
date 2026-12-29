import AppKit
import CableCore
import os

/// Catches this Mac's keyboard and trackpad and sends them to the iMac. `InputControl` decides who gets what.
///
/// Nothing here may leave this Mac without its input. All catching happens on a thread of its own, which never waits for the
/// network, the main thread or another process. Three others watch over it: macOS turns off a tap that doesn't answer,
/// `look` gives everything back if the thread hangs, and `HangGuard` ends the app if it stops altogether.
///
/// Set `onEvent` before the first call. All calls work from any thread and return at once, except that `handle` starts the guard.
final class InputCapture: @unchecked Sendable {
    enum Event {
        /// Control can begin now, or not any more.
        case ready(Bool)
        /// The iMac is ready, but this Mac couldn't start its guard or catch its input. Until the next answer of the iMac.
        case failed
        /// Whether macOS lets this Mac watch the pointer for the edge. Without a word, it does. The rest works either way.
        case edge(Bool)
        case began
        case ended(InputControl.End)
    }

    /// Where the pointer goes over to the iMac.
    struct Edge: Equatable {
        var edge: ScreenEdge
        /// In the coordinates of `CGEvent`, with y downwards.
        var screen: CGRect
        /// The part that the iMac touches, as in `EdgeCrossing`.
        var span: ClosedRange<Double>

        fileprivate var crossing: EdgeCrossing { EdgeCrossing(edge: edge, screen: screen, span: span, skipsFirst: true) }
    }

    /// Without a sign of the thread for this long, it hangs.
    private static let hangTime: TimeInterval = 1
    private static let useEvery: TimeInterval = 30
    /// For the guard and for the tap, after each answer of the iMac.
    private static let tries = 3
    private static let nextTry: TimeInterval = 0.3

    /// Called on the thread of the tap, so it must not wait.
    var onEvent: ((Event) -> Void)?
    /// For the log, which this file doesn't write itself because it sees the keys. Called on any thread, so it must not wait.
    private let report: (CaptureReport) -> Void
    // For the test. Set before the first call. The first is called on the queue of the network, the others on the thread of the tap.
    var onSent: ((InputPacket, UInt64) -> Void)?
    var onPlayed: ((UInt32, UInt64) -> Void)?
    /// Each movement while controlling.
    var onMovement: ((CGEvent) -> Void)?
    /// Each event that belongs to a gesture, what it says if that can be read, and whether this Mac got it.
    var onGesture: ((CGEvent, GestureStep?, Bool) -> Void)?

    /// What the watchers need. Nobody holds the lock during a call to macOS.
    private struct Shared {
        /// The one that keeps events from this Mac.
        var tap: CaptureTap?
        var edgeTap: CaptureTap?
        var hangGuard: HangGuard?
        var guardTries = 0
        /// Counts the answers of the iMac, so that a late guard isn't kept for the next one.
        var answer = 0
        var hasPointer = false
        /// The last sign of the thread.
        var beat: TimeInterval = 0
        var isClosed = false
    }

    private let shared = OSAllocatedUnfairLock(uncheckedState: Shared())
    private let system: CaptureSystem
    private let thread = LoopThread(name: "dev.lendlight.sender.input")
    private let watchQueue = DispatchQueue(label: "dev.lendlight.sender.input.watch", qos: .userInteractive)
    /// Apart from `watchQueue`, because macOS may take a while for the answer.
    private let permissionQueue = DispatchQueue(label: "dev.lendlight.sender.input.permission", qos: .userInitiated)
    /// Starting a guard takes a while too.
    private let guardQueue = DispatchQueue(label: "dev.lendlight.sender.input.guard", qos: .userInitiated)
    /// Apart from both, because this call isn't needed for getting back.
    private let useQueue = DispatchQueue(label: "dev.lendlight.sender.input.use")

    // Only used on `thread`.
    private var control = InputControl()
    private var channel: SenderChannel?
    private var canBegin = false
    /// Counts what is asked of this object, so that a second try doesn't come after an end.
    private var request = 0
    private var isScreenOff = false
    private var movement = InputDefaults.movement
    private var endsAtEdge = true
    private var gestures = GestureSharing.standard
    /// What still has to be done, but not in the callback of a tap, because it talks to macOS or removes that tap.
    private var later: [InputControl.Command] = []
    private var edge: Edge?
    private var crossing: EdgeCrossing?
    private var isEdgeRefused = false
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var useTime: TimeInterval = 0
    private var wasUsed = false
    private var watchers: [DispatchSourceTimer] = []

    init(system: CaptureSystem = .real, report: @escaping (CaptureReport) -> Void = CaptureReport.write) {
        self.system = system
        self.report = report
    }

    deinit {
        close()
        // macOS may still call a tap until it is removed, so each of them lives until then.
        let taps = shared.withLockUnchecked { [$0.tap, $0.edgeTap] }
        thread.perform { taps.forEach { $0?.remove() } }
        thread.stop()
    }

    /// Gives this Mac its input and pointer back before it returns, for an app that ends at once. Control can't begin any more.
    func close() {
        let taps = shared.withLockUnchecked { state in
            state.isClosed = true
            return [state.tap, state.edgeTap]
        }
        taps.forEach { $0?.disable() }
        givePointerBack(at: nil)
    }

    /// Pass on everything from `SenderRun.onInput`.
    func handle(_ link: SenderRun.InputLink) {
        switch link {
        case .answer(.ready, let channel):
            channel.setOnInput { [weak self] packet, time in
                self?.thread.perform { self?.received(packet, at: time) }
            }
            let answer = shared.withLockUnchecked { state in
                state.answer += 1
                state.guardTries = Self.tries
                return state.answer
            }
            let hasGuard = startGuard(for: answer)
            thread.perform { [self] in
                self.channel = channel
                canBegin = hasGuard
                updateEdgeTap()
                onEvent?(hasGuard ? .ready(true) : .failed)
            }
        case .answer:
            detach(.stoppedByIMac)
        case .ended:
            detach(.connection)
        case .outdated:
            break
        case .screenOff(let isOff):
            thread.perform { [self] in
                isScreenOff = isOff
                if isOff { end(.screenOff) }
            }
        }
    }

    /// Lets the pointer go over to the iMac at this edge, whenever the iMac is ready. Nil stops that.
    func watch(_ edge: Edge?) {
        thread.perform { [self] in
            self.edge = edge
            crossing = edge?.crossing
            updateEdgeTap()
        }
    }

    /// Control begins, if the iMac is ready and macOS allows it. It ends after `limit` seconds in any case. Without
    /// `endsAtEdge`, the pointer stays on the iMac when it is pushed against the edge.
    func begin(edge: ScreenEdge, position: Double?, limit: TimeInterval? = nil, endsAtEdge: Bool = true) {
        thread.perform { [self] in
            request += 1
            start(edge, position, limit, endsAtEdge, tries: Self.tries)
        }
    }

    /// As in `begin`, while controlling.
    func endAtEdge(_ isOn: Bool) {
        thread.perform { [self] in endsAtEdge = isOn }
    }

    func end() {
        thread.perform { [self] in
            request += 1
            end(.app)
        }
    }

    func use(_ source: MovementSource) {
        thread.perform { [self] in movement = source }
    }

    /// Set it before the first time of control, or change it for one that isn't empty either. It counts from the next time on.
    func use(_ gestures: GestureSharing) {
        thread.perform { [self] in self.gestures = gestures }
    }

    // MARK: On `thread`

    private func detach(_ reason: InputControl.End) {
        let answer = shared.withLockUnchecked { $0.answer }
        thread.perform { [self] in
            request += 1
            end(reason)
            guard let channel else { return }
            channel.setOnInput(nil)
            self.channel = nil
            canBegin = false
            shared.withLockUnchecked { state in
                // The guard of the next answer may be there already.
                guard state.answer == answer else { return }
                state.answer += 1
                // It ends with its last reference.
                state.hangGuard = nil
            }
            updateEdgeTap()
            onEvent?(.ready(false))
        }
    }

    /// This Mac can't do its part, so nothing offers control any more.
    private func fail() {
        canBegin = false
        updateEdgeTap()
        onEvent?(.failed)
    }

    private func start(_ edge: ScreenEdge, _ position: Double?, _ limit: TimeInterval?, _ endsAtEdge: Bool, tries: Int) {
        // An end that is still to be carried out would otherwise undo what begins here.
        doLater()
        guard !control.isControlling else { return }
        guard let channel, canBegin, !isScreenOff, shared.withLockUnchecked({ $0.hangGuard != nil }), system.isAllowed() else {
            return report(.cannotBegin)
        }
        // The one from last time can still wait for a key to be let go.
        if shared.withLockUnchecked({ $0.tap == nil }) {
            let types = CapturedEvent.types + (gestures.isEmpty ? [] : CapturedEvent.gestureTypes)
            guard let tap = system.makeTap(types, false, { [weak self] in self?.caught($0, $1) ?? true }) else {
                report(.noTap)
                guard tries > 1 else { return fail() }
                let request = request
                return watchQueue.asyncAfter(deadline: .now() + Self.nextTry) { [weak self] in
                    self?.thread.perform { [weak self] in
                        guard let self, self.request == request else { return }
                        self.start(edge, position, limit, endsAtEdge, tries: tries - 1)
                    }
                }
            }
            shared.withLockUnchecked {
                $0.tap = tap
                $0.beat = LoopThread.seconds
            }
        }
        self.endsAtEdge = endsAtEdge
        let now = LoopThread.seconds
        let isClosed = shared.withLockUnchecked {
            $0.beat = now
            // Before the pointer is gone, so that `look` gives it back whatever happens meanwhile.
            $0.hasPointer = !$0.isClosed
            return $0.isClosed
        }
        guard !isClosed else {
            shared.withLockUnchecked { $0.tap }?.disable()
            return
        }
        startWatching()
        // Whatever is pressed after this waits for the tap.
        let held = system.held()
        perform(control.begin(edge: edge, position: position,
                              held: Set(held.keys.compactMap(KeyMap.usage)), buttons: held.buttons,
                              isCapsLockOn: held.isCapsLockOn,
                              // An older iMac app still gets the shortcuts, because it knows keys.
                              gestures: channel.takesGestures ? gestures : gestures.withoutSteps, limit: limit, at: now))
        system.takePointer()
        // This thread may have hung in that call.
        if !shared.withLockUnchecked({ $0.hasPointer }) { system.givePointerBack(nil) }
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Controlling the iMac")
        if timer == nil { timer = thread.every(InputDefaults.aliveEvery / 2) { [weak self] in self?.tick() } }
        updateEdgeTap()
        declareUse(at: now)
        report(.began)
        onEvent?(.began)
    }

    /// macOS waits for the answer: whether this Mac gets the event.
    private func caught(_ event: CGEvent, _ type: CGEventType) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            thread.perform { [weak self] in self?.tapStopped(.tapStopped) }
            return true
        }
        let nanos = DispatchTime.now().uptimeNanoseconds, now = LoopThread.seconds
        let answer: InputControl.Answer
        let isGesture = CapturedEvent.gestureTypes.contains(type), step = isGesture ? GestureEvent.read(event) : nil
        switch isGesture ? .input(step.map { .gesture($0.kind, $0.phase) } ?? .gesturePart, step.map(InputEvent.gesture))
            : CapturedEvent(event, type, movement: movement) {
        case .input(let captured, let input):
            answer = control.captured(captured, input, at: now)
            if captured == .move, !answer.passes { onMovement?(event) }
            if isGesture { onGesture?(event, step, answer.passes) }
        case .capsLock(let isOn):
            answer = control.capsLock(isOn: isOn, at: now)
        case .notShared:
            return true
        }
        if !answer.passes { wasUsed = true }
        perform(answer.commands, nanos: nanos)
        if !answer.passes, let step, gestures.endsHere(step.kind, step.phase) {
            GestureEvent.removeMovement(from: event)
            return true
        }
        return answer.passes
    }

    private func received(_ packet: InputPacket, at time: UInt64) {
        control.heard(at: LoopThread.seconds)
        switch packet.event {
        case .played(let sequence): onPlayed?(sequence, time)
        case .pushedBack(let position): if endsAtEdge { end(.pushedBack(position: position)) }
        case .stopped: end(.stoppedByIMac)
        default: break
        }
    }

    private func tick() {
        let now = LoopThread.seconds
        shared.withLockUnchecked { $0.beat = now }
        perform(control.tick(at: now))
        if shared.withLockUnchecked({ $0.hasPointer }) {
            system.keepPointerHidden()
            // Another thread may have given it back during that call.
            if !shared.withLockUnchecked({ $0.hasPointer }) { system.givePointerBack(nil) }
        }
        if wasUsed, now - useTime >= Self.useEvery { declareUse(at: now) }
    }

    private func end(_ reason: InputControl.End) {
        perform(control.end(reason, at: LoopThread.seconds))
        doLater()
    }

    private func tapStopped(_ reason: InputControl.End) {
        perform(control.tapStopped(reason))
        doLater()
    }

    private func perform(_ commands: [InputControl.Command], nanos: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        for command in commands {
            switch command {
            case .send(let event):
                channel?.send(event, nanos: nanos, onSent: onSent)
            case .wait(let time):
                thread.after(time) { [weak self] in
                    guard let self else { return }
                    self.perform(self.control.goOn(at: LoopThread.seconds))
                }
            case .ended, .removeTap:
                if later.isEmpty { thread.perform { [weak self] in self?.doLater() } }
                later.append(command)
            }
        }
    }

    private func doLater() {
        let commands = later
        later = []
        for command in commands {
            switch command {
            case .ended(let reason): ended(reason)
            case .removeTap: removeTap()
            case .send, .wait: break
            }
        }
    }

    private func ended(_ reason: InputControl.End) {
        var place: CGPoint?
        if case .pushedBack(let position) = reason { place = edge?.crossing.place(at: position) }
        givePointerBack(at: place)
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
        report(.ended(.init(reason)))
        updateEdgeTap()
        onEvent?(.ended(reason))
    }

    private func removeTap() {
        let tap = shared.withLockUnchecked { state in
            defer { state.tap = nil }
            return state.tap
        }
        tap?.remove()
        timer?.invalidate()
        timer = nil
        updateEdgeTap()
    }

    /// Any thread. Only the first call after `start` counts, because macOS counts how often the pointer was hidden.
    private func givePointerBack(at place: CGPoint?) {
        let hadPointer = shared.withLockUnchecked { state in
            defer { state.hasPointer = false }
            return state.hasPointer
        }
        if hadPointer { system.givePointerBack(place) }
    }

    /// Also apart from the thread, because macOS may take a while.
    private func declareUse(at time: TimeInterval) {
        useTime = time
        wasUsed = false
        useQueue.async(execute: system.declareUse)
    }

    /// Watches the pointer while the iMac is ready and isn't controlled. This one only listens and can't hold anything up.
    private func updateEdgeTap() {
        let isWanted = edge != nil && channel != nil && canBegin && !control.isControlling && system.isAllowed()
        let present = shared.withLockUnchecked { $0.edgeTap }
        if isWanted, present == nil {
            crossing = edge?.crossing
            let tap = system.makeTap(CapturedEvent.movementTypes, true) { [weak self] in
                self?.moved($0, $1)
                return true
            }
            shared.withLockUnchecked { $0.edgeTap = tap }
            if isEdgeRefused != (tap == nil) {
                isEdgeRefused.toggle()
                if isEdgeRefused { report(.noEdgeTap) }
                onEvent?(.edge(!isEdgeRefused))
            }
        } else if !isWanted {
            removeEdgeTap()
        }
        let hasTap = shared.withLockUnchecked { $0.tap != nil || $0.edgeTap != nil }
        if hasTap { startWatching() } else { stopWatching() }
    }

    private func removeEdgeTap() {
        let tap = shared.withLockUnchecked { state in
            defer { state.edgeTap = nil }
            return state.edgeTap
        }
        tap?.remove()
    }

    private func moved(_ event: CGEvent, _ type: CGEventType) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Not at once, or a slow Mac would do nothing else.
            return watchQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.thread.perform { [weak self] in
                    self?.removeEdgeTap()
                    self?.updateEdgeTap()
                }
            }
        }
        guard CapturedEvent.movementTypes.contains(type), let edge else { return }
        let way = movement.movement(in: event)
        guard let position = crossing?.moved(dx: way.dx, dy: way.dy, at: event.location,
                                             buttonHeld: type != .mouseMoved) else { return }
        begin(edge: edge.edge, position: position)
    }

    // MARK: The watchers, on `watchQueue` and `permissionQueue`

    private func startWatching() {
        guard watchers.isEmpty else { return }
        func every(_ interval: TimeInterval, on queue: DispatchQueue, _ look: @escaping () -> Void) -> DispatchSourceTimer {
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(10))
            timer.setEventHandler(handler: look)
            timer.resume()
            return timer
        }
        watchers = [every(HangWatch.step, on: watchQueue) { [weak self] in self?.look() },
                    every(1, on: permissionQueue) { [weak self] in self?.checkPermission() }]
    }

    private func stopWatching() {
        watchers.forEach { $0.cancel() }
        watchers = []
        watchQueue.async { [self] in _ = shared.withLockUnchecked { $0.hangGuard }?.tell(isHolding: false) }
    }

    private func look() {
        let state = shared.withLockUnchecked { $0 }
        if let tap = state.tap {
            if LoopThread.seconds - state.beat > Self.hangTime {
                tap.disable()
                givePointerBack(at: nil)
            } else if !tap.isEnabled {
                // macOS doesn't always say so. This also ends control properly after a hang.
                thread.perform { [weak self] in self?.tapStopped(.tapStopped) }
            }
        }
        let isHolding = shared.withLockUnchecked { $0.hasPointer || $0.tap != nil }
        if let hangGuard = state.hangGuard, !hangGuard.tell(isHolding: isHolding) {
            report(.guardGone)
            shared.withLockUnchecked { if $0.hangGuard === hangGuard { $0.hangGuard = nil } }
            thread.perform { [weak self] in self?.end(.noGuard) }
            guardQueue.async { [weak self] in self?.replaceGuard(for: state.answer) }
        }
    }

    private func replaceGuard(for answer: Int) {
        guard !startGuard(for: answer) else { return }
        thread.perform { [weak self] in
            guard let self, self.shared.withLockUnchecked({ $0.answer == answer && $0.hangGuard == nil }) else { return }
            self.fail()
        }
    }

    /// Returns whether there is a guard. Not on `thread`, because it waits for the new process.
    private func startGuard(for answer: Int) -> Bool {
        while shared.withLockUnchecked({ state in
            guard state.answer == answer, state.guardTries > 0, !state.isClosed else { return false }
            state.guardTries -= 1
            return true
        }) {
            guard let hangGuard = system.makeGuard() else { continue }
            return shared.withLockUnchecked { state in
                guard state.answer == answer else { return false }
                state.hangGuard = hangGuard
                return true
            }
        }
        return false
    }

    /// If the user takes the permission away while a tap is there, macOS can stop all input.
    private func checkPermission() {
        guard !system.isAllowed() else { return }
        shared.withLockUnchecked { $0.tap }?.disable()
        thread.perform { [weak self] in
            self?.tapStopped(.noPermission)
            self?.updateEdgeTap()
        }
    }
}
