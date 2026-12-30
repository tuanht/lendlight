import CableCore
import Foundation
import Network
import os

/// One connection that the iMac allowed. It carries pictures, one `StreamSender` after another, and stays open
/// between them. It ends by itself when the other side is gone, or says nothing for 3 seconds.
final class SenderChannel: @unchecked Sendable {
    /// Small parts, few at a time: with a whole frame queued, Network.framework may write it to the
    /// end before it reads the confirmation that has arrived meanwhile.
    private static let partSize = 1 << 20
    private static let mostParts = 2
    /// The iMac says what it knows right after `allowed`.
    private static let featuresPatience = DispatchTimeInterval.seconds(2)
    /// The same bytes for every message of the speed test.
    private static let testMessage = Message(type: .speedTest, payload: Data(count: SpeedTest.messageBytes))

    // Set these before `start`. Called on `network`.
    /// The user of the iMac wants to see the picture, or not any more.
    var onRequest: ((ModeMessage) -> Void)?
    /// The iMac takes `brightness` messages, and this Mac shows its picture there or not. Called again after each `mode`
    /// that goes out, and never for an older iMac app, which would close the connection at the first such message.
    var onBrightnessReady: ((_ isDisplayOn: Bool) -> Void)?
    var onBrightness: ((BrightnessMessage) -> Void)?
    /// The iMac's app is so old that it doesn't say what it knows. Called with false if it does later.
    var onOutdated: ((Bool) -> Void)?
    /// The iMac's answer after `wantsInput`, and again when it changes.
    var onReadiness: ((InputReadiness) -> Void)?
    /// After `wantsInput`: the iMac's app is too old for that.
    var onInputOutdated: (() -> Void)?
    /// The speed of the cable is `measuring` at first. Called when that changes.
    var onCableSpeed: ((CableSpeed) -> Void)?
    /// The connection ended, and why. Never after `close`.
    var onEnd: ((String) -> Void)?

    private struct State {
        var hasEnded = false
        /// Says goodbye, and waits for the iMac to close the connection. Set together with `hasEnded`, because `read` would
        /// otherwise stop in between.
        var isLeaving = false
        var lastFrame: UInt32 = 0
        var onAck: ((UInt32, UInt64) -> Void)?
        var isForInput = false
        var takesGestures = false
        var onInput: ((InputPacket, UInt64) -> Void)?
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    let iMac: Peer
    /// The pixels of the iMac's screen. It refuses a larger picture.
    let panel: PixelSize
    private let connection: NWConnection
    private let network = DispatchQueue(label: "dev.lendlight.sender.network", qos: .userInteractive)
    // Only used on `network`.
    private var decoder = MessageDecoder(limit: 4096)
    private var unsent: [(part: Data, endsMessage: Bool, onSent: ((UInt64) -> Void)?)] = []
    private var partsUnderWay = 0
    /// The rest of a message is still in `unsent`.
    private var isInMessage = false
    private var speedTest = SpeedTest()
    /// What `onCableSpeed` heard last.
    private var cableSpeed = CableSpeed.measuring
    /// Messages that wait for the end of the speed test, because the iMac takes no test after a `mode`.
    private var heldBack: [(message: Message, header: Data, onSent: ((UInt64) -> Void)?)] = []
    private var features: IMacFeatures?
    private var isOutdated = false
    /// What the iMac was told last. Before the first one, it takes no `brightness` messages.
    private var mode: ModeMessage?
    /// The only one for this connection, whatever its mode is.
    private let input: InputLine
    private var readiness: InputReadiness?
    /// The iMac heard of the mode `input` in this connection, so it may answer.
    private var hasAskedForInput = false
    private var silence = Silence(from: 0)
    private var timer: DispatchSourceTimer?
    /// Without a window, macOS would slow the timer down, and the iMac would hear nothing for too long. The Mac still sleeps by
    /// itself.
    private var activity: NSObjectProtocol?

    /// `connection` is ready.
    init(_ connection: NWConnection, to iMac: Peer, panel: PixelSize, keys: SessionKeys) {
        self.connection = connection
        self.iMac = iMac
        self.panel = panel
        input = InputLine(keys)
    }

    var hasEnded: Bool { state.withLockUnchecked { $0.hasEnded } }

    /// The number of the last frame of this connection. Set it before sending the frame.
    var lastFrame: UInt32 {
        get { state.withLockUnchecked { $0.lastFrame } }
        set { state.withLockUnchecked { $0.lastFrame = newValue } }
    }

    /// Called on `network` with the number of the confirmed frame, and with the time.
    func setOnAck(_ onAck: ((UInt32, UInt64) -> Void)?) {
        state.withLockUnchecked { $0.onAck = onAck }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let error), .failed(let error): self?.end("\(error)")
            default: break
            }
        }
        // False when the cable is pulled, for example.
        connection.viabilityUpdateHandler = { [weak self] in
            if !$0 { self?.end("the network can't carry it any more") }
        }
        network.async { [self] in
            guard !hasEnded else { return }
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Connected to the iMac")
            silence = Silence(from: Self.seconds)
            let timer = DispatchSource.makeTimerSource(queue: network)
            timer.schedule(deadline: .now(), repeating: Silence.heartbeatInterval, leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in self?.beat() }
            timer.resume()
            self.timer = timer
            read()
            network.asyncAfter(deadline: .now() + SpeedTest.featuresPatience) { [weak self] in
                guard let self, !self.hasEnded else { return }
                let wasHolding = self.speedTest.isHolding
                self.speedTest.featuresAreLate()
                if wasHolding, !self.speedTest.isHolding {
                    log("speed test: skipped, no features within \(SpeedTest.featuresPatience) s")
                }
                self.followTest()
            }
            network.asyncAfter(deadline: .now() + Self.featuresPatience) { [weak self] in
                guard let self, !self.hasEnded, self.features == nil else { return }
                self.isOutdated = true
                self.onOutdated?(true)
                self.useInputMode()
                self.heardFeatures(knowsTest: false)
            }
        }
    }

    /// The connection can't go on. Only the first call counts.
    func end(_ reason: String) {
        if finish() { onEnd?(reason) }
    }

    /// This Mac wants no connection any more. The iMac hears of it, so that it doesn't wait for this Mac to come back.
    func close() {
        guard finish(isLeaving: true) else { return }
        // It keeps `self` until then.
        network.asyncAfter(deadline: .now() + .milliseconds(300)) { self.connection.cancel() }
    }

    private func finish(isLeaving: Bool = false) -> Bool {
        let isFirst = state.withLockUnchecked { state in
            defer {
                if !state.hasEnded { state.isLeaving = isLeaving }
                state.hasEnded = true
                state.onAck = nil
                state.onInput = nil
            }
            return !state.hasEnded
        }
        guard isFirst else { return false }
        network.async { [self] in
            timer?.cancel()
            timer = nil
            activity.map(ProcessInfo.processInfo.endActivity)
            activity = nil
            heldBack = []
            guard isLeaving else {
                unsent = []
                return connection.cancel()
            }
            dropUnsentMessages()
            unsent.append((Message(type: .goodbye, payload: Data()).encoded(), true, nil))
            sendParts()
        }
        return true
    }

    /// Keeps the rest of a message that has begun, because the iMac would take whatever comes next for a part of it.
    private func dropUnsentMessages() {
        let rest = isInMessage ? (unsent.firstIndex(where: \.endsMessage) ?? -1) + 1 : 0
        unsent.removeSubrange(rest...)
    }

    /// The clock of `silence` and `speedTest`.
    private static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func beat() {
        guard !hasEnded else { return }
        if silence.isTooLong(at: Self.seconds) { return end("the iMac said nothing for 3 seconds") }
        // Whatever is on its way already shows that this Mac is there.
        if unsent.isEmpty, partsUnderWay == 0 { transmit(Message(type: .heartbeat, payload: Data())) }
    }

    /// Returns the number of bytes. `onSent` gets the time when the last of them was handed to the network.
    @discardableResult
    func transmit(_ message: Message, onSent: ((UInt64) -> Void)? = nil) -> Int {
        let header = message.encodedHeader
        network.async { self.queue(message, header, onSent) }
        return header.count + message.payload.count
    }

    /// On `network`.
    private func queue(_ message: Message, _ header: Data, _ onSent: ((UInt64) -> Void)? = nil) {
        guard !hasEnded else { return }
        let payload = message.payload
        // It was meant for the connection before this one. The iMac would close this one.
        if message.type == .brightness, !takesBrightness { return }
        if speedTest.isHolding, message.type != .heartbeat, message.type != .speedTest {
            return heldBack.append((message, header, onSent))
        }
        unsent.append((header, false, nil))
        for start in Swift.stride(from: payload.startIndex, to: payload.endIndex, by: Self.partSize) {
            unsent.append((payload[start ..< min(start + Self.partSize, payload.endIndex)], false, nil))
        }
        unsent[unsent.count - 1].onSent = onSent
        unsent[unsent.count - 1].endsMessage = true
        sendParts()
        if message.type == .mode, let mode = try? ModeMessage(decoding: payload) {
            self.mode = mode
            readiness = nil
            tellBrightnessReady()
            useInputMode()
        }
    }

    private func sendParts() {
        while !unsent.isEmpty, partsUnderWay < Self.mostParts {
            partsUnderWay += 1
            let (part, endsMessage, onSent) = unsent.removeFirst()
            isInMessage = !endsMessage
            connection.send(content: part, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error { return self.end("\(error)") }
                onSent?(DispatchTime.now().uptimeNanoseconds)
                self.network.async {
                    self.partsUnderWay -= 1
                    self.sendParts()
                }
            })
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            let time = DispatchTime.now().uptimeNanoseconds
            guard let self else { return }
            self.network.async {
                if self.state.withLockUnchecked({ $0.isLeaving }) {
                    // Closing with unread data would reset the connection, and the iMac might then miss the goodbye.
                    return isComplete || error != nil ? self.connection.cancel() : self.read()
                }
                guard !self.hasEnded else { return }
                if data != nil { self.silence.heard(at: Self.seconds) }
                do {
                    for message in try data.map({ try self.decoder.append($0) }) ?? [] { try self.handle(message, at: time) }
                } catch {
                    return self.end("bad data: \(error)")
                }
                // Network.framework can report "Network is down" when the other side only closed.
                if let error { return self.end("\(error)") }
                if isComplete { return self.end("the iMac closed it") }
                self.read()
            }
        }
    }

    private func handle(_ message: Message, at time: UInt64) throws {
        guard !hasEnded else { return }
        switch message.type {
        case .ack:
            let number = try message.acknowledgedFrame()
            // After the last picture, some confirmations can still come.
            let (last, onAck) = state.withLockUnchecked { ($0.lastFrame, $0.onAck) }
            guard number <= last else { return end("it confirmed a frame that was never sent") }
            onAck?(number, time)
        case .mode:
            let request = try ModeMessage(decoding: message.payload)
            switch request {
            case .showDisplay, .hideDisplay:
                onRequest?(request)
            case .state(let readiness):
                guard hasAskedForInput else { throw WireError.malformed }
                // It can cross with another mode of this Mac.
                guard mode == .input else { return }
                self.readiness = readiness
                onReadiness?(readiness)
            case .display, .idle, .input:
                throw WireError.malformed
            }
        case .input:
            guard hasAskedForInput else { throw WireError.malformed }
            let packet = try input.open(message.payload)
            guard packet.event.isFrom(.receiver) else { throw WireError.malformed }
            state.withLockUnchecked { $0.onInput }?(packet, time)
        case .goodbye:
            end("Lendlight Display was quit")
        case .status:
            // The screen that sleeps or is locked is the Mac's. Other kinds may come later.
            guard try ScreenStatus(decoding: message.payload) == nil else { throw WireError.malformed }
            guard let features = try IMacFeatures(decoding: message.payload) else { return }
            self.features = features
            state.withLockUnchecked { $0.takesGestures = features.gestures }
            if isOutdated {
                isOutdated = false
                onOutdated?(false)
            }
            tellBrightnessReady()
            useInputMode()
            heardFeatures(knowsTest: features.speedTest)
        case .speedTest:
            guard message.payload.isEmpty else { throw WireError.malformed }
            let wasHolding = speedTest.isHolding
            let count = try speedTest.answered(at: Double(time) / 1e9)
            // It ended by itself, and there still is no result.
            if wasHolding, !speedTest.isHolding, speedTest.speed == .unknown {
                log("speed test: no result, the \(speedTest.answers) answers came too close together")
            }
            followTest(sending: count)
        case .brightness:
            let brightness = try BrightnessMessage(decoding: message.payload)
            switch brightness {
            case .state, .changed, .hideSettings: onBrightness?(brightness)
            // Only the Mac sends these.
            case .source, .noSource, .step, .showSettings: throw WireError.malformed
            }
        case .heartbeat:
            break
        default:
            throw WireError.malformed
        }
    }

    // MARK: Speed test, on `network`

    private func heardFeatures(knowsTest: Bool) {
        let count = speedTest.heard(knowsTest: knowsTest, at: Self.seconds)
        followTest(sending: count)
        // Only the beginning of the test asks for messages here.
        guard count > 0 else { return }
        network.asyncAfter(deadline: .now() + SpeedTest.limit) { [weak self] in self?.testLimitReached() }
    }

    private func testLimitReached() {
        // After the test, `unsent` holds what must not get lost.
        guard !hasEnded, speedTest.isHolding else { return }
        // A heartbeat can go with the test messages, because the next one is at most a second away.
        dropUnsentMessages()
        speedTest.limitReached()
        if speedTest.speed == .unknown { log("speed test: no result at its limit, \(speedTest.answers) answers") }
        followTest()
    }

    /// Does what `speedTest` decided. Call it after each change.
    private func followTest(sending count: Int = 0) {
        for _ in 0 ..< count { queue(Self.testMessage, Self.testMessage.encodedHeader) }
        if speedTest.speed != cableSpeed, !hasEnded {
            cableSpeed = speedTest.speed
            onCableSpeed?(cableSpeed)
        }
        guard !speedTest.isHolding else { return }
        // `queue` can put a mode of its own between two of them, just as without a test.
        let messages = heldBack
        heldBack = []
        for (message, header, onSent) in messages { queue(message, header, onSent) }
    }

    // MARK: Input

    var isForInput: Bool { state.withLockUnchecked { $0.isForInput } }

    /// Whether the connection is for the keyboard and trackpad while there is no picture. An older iMac app never hears of it,
    /// because it would close the connection.
    func wantsInput(_ isOn: Bool) {
        state.withLockUnchecked { $0.isForInput = isOn }
        network.async { self.useInputMode() }
    }

    /// Whether the iMac plays gestures. It says so before it is ready for input.
    var takesGestures: Bool { state.withLockUnchecked { $0.takesGestures } }

    /// Changes between `idle` and `input`. The picture has to end first, which `SenderPicture` tells the iMac with `idle`.
    private func useInputMode() {
        guard !hasEnded else { return }
        let isForInput = isForInput
        if isForInput, features?.input == false || isOutdated { onInputOutdated?() }
        if isForInput, mode == .idle, features?.input == true {
            hasAskedForInput = true
            use(.input)
        } else if !isForInput, mode == .input {
            use(.idle)
        }
    }

    /// Goes out before whatever still waits for `network`, such as a `display` and its frames.
    private func use(_ mode: ModeMessage) {
        let message = Message(type: .mode, payload: mode.encoded())
        queue(message, message.encodedHeader)
    }

    /// Called on `network` with each packet of the iMac and the time when it arrived. Nil stops that. It must not wait.
    func setOnInput(_ onInput: ((InputPacket, UInt64) -> Void)?) {
        state.withLockUnchecked { if !$0.hasEnded || onInput == nil { $0.onInput = onInput } }
    }

    /// Returns at once. The event goes out in a message of its own, unless the iMac takes no input now, or no gestures.
    /// `nanos` is the time of the event. `onSent` gets the packet, and the time when it was handed to the network.
    func send(_ event: InputEvent, nanos: UInt64, onSent: ((InputPacket, UInt64) -> Void)? = nil) {
        network.async { [self] in
            guard !hasEnded, mode == .input, readiness == .ready else { return }
            if case .gesture = event, features?.gestures != true { return }
            do {
                let (packet, message) = try input.seal(event, nanos: nanos)
                sendAtOnce(message)
                onSent?(packet, DispatchTime.now().uptimeNanoseconds)
            } catch {
                end("cannot encrypt the input")
            }
        }
    }

    /// Without the limit for parts under way, because an event must not wait for the one before it.
    private func sendAtOnce(_ message: Message) {
        guard unsent.isEmpty, !isInMessage else {
            return unsent.append((message.encoded(), true, nil))
        }
        connection.send(content: message.encoded(), completion: .contentProcessed { [weak self] error in
            if let error { self?.end("\(error)") }
        })
    }

    private var takesBrightness: Bool { features?.brightness == true && mode != nil }

    private func tellBrightnessReady() {
        if takesBrightness, let mode { onBrightnessReady?(mode == .display) }
    }
}
