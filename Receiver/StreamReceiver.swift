import AppKit
import CableCore
import Network
import os

/// Shows the picture of one Mac at a time, and lets only Macs in that the user allowed.
final class StreamReceiver {
    struct Status: Equatable {
        var approved: [Peer] = []
        var connected: ConnectedMac?
        var problem: SearchProblem?
        /// Nil until the first look.
        var hasCable: Bool?
        /// Automatic brightness should be on again, but only the user can do that now.
        var needsAutomaticBrightness = false
        /// The user's answer for each Mac that asked to control this iMac, by `Identity.id(of:)` of its key.
        var controlAnswers: [String: Bool] = [:]
        /// Whether macOS lets this app play input. Counts as allowed as long as no Mac may control this iMac.
        var isInputAllowed = true
    }

    enum BrightnessUse {
        /// For tests, which may run on a Mac whose brightness is none of their business.
        case none
        case normal
        /// Automatic brightness can't be turned off, to test the instructions for it.
        case failingSwitch
    }

    enum InputUse {
        /// The iMac tells no Mac that it could take input.
        case none
        case normal
        /// Reports what was played.
        case test(InputRecorder)
    }

    /// Whoever is on the cable can open connections. Only one of them gets the screen.
    private static let mostSessions = 8

    /// Called on a queue of its own when the status changed. Set it before `start`.
    var onChange: ((Status) -> Void)?

    private let smallWindow: Bool
    private let queue = DispatchQueue(label: "dev.lendlight.receiver.network", qos: .userInteractive)

    // Only used on `queue`.
    private let listener: CableListener
    private var sessions: [ReceiverSession] = []
    private var status = Status()
    private var published: Status?
    private var declined = DeclinedKeys()
    private var screen = IMacScreen()
    private let power: ScreenPower
    private let brightnessUse: BrightnessUse
    private var brightnessLock: BrightnessLock?
    private var brightness: BrightnessControl?
    private var brightnessOwner = BrightnessOwner()
    private let inputUse: InputUse
    private var player: InputPlayer?
    private let makePlayer: (InputRecorder?) -> InputPlayer
    fileprivate private(set) var isControlled = false
    private var controlQuestion = ControlQuestion()
    /// Shows `controlQuestion`.
    private var userQuestion: UserQuestion?
    private var isListening = false, isStopping = false
    fileprivate private(set) var credentials: Credentials

    init(credentials: Credentials, loopback: Bool, smallWindow: Bool, brightness: BrightnessUse = .none, input: InputUse = .none,
         makePlayer: @escaping (InputRecorder?) -> InputPlayer = { InputPlayer(recorder: $0) }) {
        self.credentials = credentials
        self.smallWindow = smallWindow
        brightnessUse = brightness
        inputUse = input
        self.makePlayer = makePlayer
        power = ScreenPower(queue: queue)
        listener = CableListener(id: Identity.id(of: credentials.identity.publicKey), loopback: loopback, queue: queue)
    }

    func start() {
        queue.async { [self] in
            listener.onConnection = { [weak self] in self?.accept($0, on: $1) }
            listener.onProblem = { [weak self] problem in
                log(problem.map { "\($0): macOS doesn't let this app use the local network" } ?? "the local network is allowed again")
                self?.status.problem = problem
                self?.update()
            }
            listener.onLook = { [weak self] in
                self?.status.hasCable = $0
                self?.power.keepSystemAwake($0)
                self?.follow(.unused(for: Self.unusedTime))
                self?.checkInputPermission()
                self?.update()
            }
            if InputPlayer.wasCutOff { usePlayer()?.releaseLeftovers() }
            startBrightness()
        }
    }

    private func listen() {
        guard !isListening, !isStopping else { return }
        isListening = true
        listener.start()
        update()
    }

    /// Asks the Mac for its picture, if it is connected. `id` is `Identity.id(of:)` of its key.
    func showDisplay(_ id: String) {
        queue.async { self.sessions(of: id).forEach { $0.request(.showDisplay) } }
    }

    /// Returns to the iMac's desktop at once, and asks the Mac to stop sending. It then doesn't connect again by itself.
    func hideDisplay(_ id: String) {
        queue.async { self.sessions(of: id).forEach { $0.request(.hideDisplay) } }
    }

    /// Removes the key of the Mac and ends its connection. The Mac then has to ask again.
    func forget(_ id: String) {
        queue.async { [self] in
            log("the user forgets a Mac")
            for peer in credentials.trusted.all where Identity.id(of: peer.publicKey) == id {
                do { try credentials.forget(peer.publicKey) } catch { log("cannot save the approved Macs: \(error)") }
            }
            sessions(of: id).forEach { $0.end("the user forgot this Mac", isOnPurpose: true) }
            update()
        }
    }

    /// Says goodbye, ends the connections and takes the name off the network, within about 0.3 seconds.
    func stop() {
        queue.sync {
            isStopping = true
            // First, because the app ends soon after this.
            player?.stop()
            sessions.forEach { $0.quit() }
            listener.stop()
            power.release()
            brightness?.giveBackNow()
        }
    }

    var isConnected: Bool { queue.sync { status.connected != nil } }

    private func sessions(of id: String) -> [ReceiverSession] {
        sessions.filter { $0.mac?.id == id }
    }

    private func accept(_ connection: NWConnection, on cable: Cable) {
        guard sessions.count < Self.mostSessions else {
            log("too many connections, refused one from \(connection.endpoint)")
            return connection.cancel()
        }
        let session = ReceiverSession(connection, cable: cable, queue: queue, smallWindow: smallWindow, receiver: self)
        sessions.append(session)
        session.start()
    }

    fileprivate func isBusy(for session: ReceiverSession) -> Bool {
        sessions.contains { $0 !== session && $0.hasScreen }
    }

    /// Call it when `hasScreen` or `mac` of a session may have changed.
    fileprivate func update() {
        listener.isBusy = sessions.contains(where: \.hasScreen)
        status.connected = sessions.lazy.compactMap(\.mac).first
        status.approved = credentials.trusted.all
        status.controlAnswers = Dictionary(uniqueKeysWithValues: status.approved.compactMap { peer in
            credentials.trusted.mayControl(peer.publicKey).map { (Identity.id(of: peer.publicKey), $0) }
        })
        guard status != published else { return }
        published = status
        onChange?(status)
    }

    /// Keeps the iMac unlocked while a Mac is connected, or lets macOS lock it as usual.
    func keepUnlocked(_ on: Bool) {
        queue.async { self.follow(.keepUnlocked(on)) }
    }

    fileprivate var standsBy: Bool { screen.standsBy }

    /// Events of a Mac only from the one that is approved and connected.
    fileprivate func follow(_ event: IMacScreen.Event) {
        let action = screen.handle(event, at: ReceiverSession.seconds)
        power.keepScreenAwake(screen.staysAwake)
        if let action { power.perform(action) }
        guard action != .sleep else {
            // The level comes back only when the screen is off, so that it doesn't light up first.
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.adjustDim() }
            return
        }
        // After the end, the call above does it.
        if status.connected != nil || screen.isDim { adjustDim() }
    }

    private func adjustDim() {
        guard !isStopping else { return }
        brightness?.setDim(screen.isDim)
    }

    /// Seconds since the last key, click or movement, also of a Mac that controls this iMac.
    private static var unusedTime: TimeInterval {
        CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
    }

    fileprivate func allowed(_ peer: Peer) {
        do { try credentials.trust(peer) } catch { log("cannot save the approved Macs: \(error)") }
    }

    fileprivate func declined(_ peer: Peer) {
        declined.add(peer.publicKey, at: ReceiverSession.seconds)
    }

    fileprivate func wasJustDeclined(_ publicKey: Data) -> Bool {
        declined.contains(publicKey, at: ReceiverSession.seconds)
    }

    /// `isOnPurpose` when a user or an app ended it, so that the Mac isn't expected back soon.
    fileprivate func ended(_ session: ReceiverSession, isOnPurpose: Bool) {
        sessions.removeAll { $0 === session }
        if session.isAllowed { releaseBrightness(isOnPurpose: isOnPurpose) }
        if !sessions.contains(where: { $0.mac != nil }) { follow(.ended) }
        update()
    }
}

// MARK: Input, on `queue`

extension StreamReceiver {
    /// Nil when this iMac takes no input at all.
    fileprivate func usePlayer() -> InputPlayer? {
        if player == nil {
            switch inputUse {
            case .none: break
            case .normal: player = makePlayer(nil)
            case .test(let recorder): player = makePlayer(recorder)
            }
            player?.onControlled = { [weak self] isControlled in
                self?.queue.async {
                    self?.isControlled = isControlled
                    self?.update()
                }
            }
        }
        return player
    }

    fileprivate var takesInput: Bool { if case .none = inputUse { false } else { true } }

    /// The approval for the display says nothing about control: only a clear yes counts.
    fileprivate func readiness(for publicKey: Data) -> InputReadiness {
        guard takesInput, let mayControl = credentials.trusted.mayControl(publicKey) else { return takesInput ? .asking : .refused }
        guard mayControl, let player = usePlayer() else { return .refused }
        return player.isAllowed ? .ready : .noPermission
    }

    /// The user's decision about a Mac that asked before. A no also ends control at once, and the Mac gets its keyboard and
    /// trackpad back.
    func allowControl(_ id: String, _ isAllowed: Bool) {
        queue.async { [self] in
            guard let peer = credentials.trusted.all.first(where: { Identity.id(of: $0.publicKey) == id }),
                  credentials.trusted.mayControl(peer.publicKey) != nil else { return }
            decide(isAllowed, about: peer.publicKey)
        }
    }

    private func decide(_ isAllowed: Bool, about publicKey: Data) {
        log("the user \(isAllowed ? "lets the Mac" : "doesn't let the Mac") control this iMac")
        credentials.setMayControl(isAllowed, publicKey)
        checkInputPermission()
        sessions.filter { $0.publicKey == publicKey }.forEach { isAllowed ? $0.checkInput() : $0.stopInput() }
        update()
        do { try credentials.saveTrusted() } catch { log("cannot save the approved Macs: \(error)") }
    }

    private func checkInputPermission() {
        guard credentials.trusted.all.contains(where: { credentials.trusted.mayControl($0.publicKey) == true }) else { return }
        status.isInputAllowed = usePlayer()?.isAllowed ?? true
    }

    /// The answer reaches the Mac when there is one.
    fileprivate func askForControl(_ publicKey: Data) {
        guard let wait = controlQuestion.wants(publicKey, at: ReceiverSession.seconds) else { return }
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in self?.showControlQuestion() }
    }

    private func showControlQuestion() {
        guard !isStopping, let shown = controlQuestion.show(at: ReceiverSession.seconds),
              let peer = credentials.trusted.all.first(where: { $0.publicKey == shown.publicKey }) else { return }
        log("asking the user about control")
        userQuestion = UserQuestion(.control(name: peer.name)) { [weak self] isAllowed in
            guard let self else { return }
            self.queue.async {
                // The Mac may have left since the click.
                guard self.controlQuestion.answered(shown) else { return }
                self.userQuestion = nil
                self.decide(isAllowed, about: shown.publicKey)
                if isAllowed, let player = self.player, !player.isAllowed { player.askForPermission() }
            }
        }
    }

    fileprivate func stopAsking(_ publicKey: Data) {
        guard controlQuestion.withdraw(publicKey) else { return }
        userQuestion?.withdraw()
        userQuestion = nil
    }
}

// MARK: Brightness, on `queue`

extension StreamReceiver {
    /// Gives back what a crash left behind, and only then lets a Mac in.
    private func startBrightness() {
        guard brightnessUse != .none, !isStopping else { return listen() }
        guard let lock = BrightnessLock() else {
            if !isListening { log("another process changes the brightness, so this one waits until that ends") }
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startBrightness() }
            return listen()
        }
        brightnessLock = lock
        let control = BrightnessControl(queue: queue, refusesSwitch: brightnessUse == .failingSwitch)
        control.onState = { [weak self] in self?.report($0) }
        control.onChanged = { [weak self] in self?.report(.changed(level: $0)) }
        control.onShow = { level in DispatchQueue.main.async { BrightnessIndicator.shared.show(level) } }
        control.onNeedsAutomaticByHand = { [weak self] in
            self?.status.needsAutomaticBrightness = $0
            self?.update()
        }
        brightness = control
        control.start { [weak self] in
            guard let self else { return }
            // Those that came in while another process had the brightness.
            self.sessions.forEach(self.offerBrightness)
            self.listen()
        }
    }

    /// Call it when a Mac is allowed. An older one ignores the message, and never asks for anything. It also tells whether this
    /// iMac understands input and gestures.
    fileprivate func offerBrightness(to session: ReceiverSession) {
        session.tellFeatures(IMacFeatures(brightness: brightness != nil, input: takesInput, gestures: takesInput,
                                         speedTest: true))
        guard brightness != nil, let publicKey = session.publicKey else { return }
        perform(brightnessOwner.connected(publicKey))
    }

    fileprivate func receive(_ message: BrightnessMessage, from session: ReceiverSession) {
        guard let brightness else { return }
        if session.takesState() { session.send(brightness.state) }
        switch message {
        case .source:
            // The Mac may not know yet that the user doesn't want the picture any more.
            if session.isPictureShown { brightness.receive(message) }
        case .noSource, .step:
            brightness.receive(message)
        case .showSettings:
            guard session.isPictureShown else { return }
            session.showSettings(isReadable: brightness.state.automatic != .unknown)
        case .hideSettings:
            endSettings(showsPicture: true)
        case .state, .changed:
            break
        }
    }

    /// The iMac gets back what it had. Brightness keys work on, if the connection stays.
    fileprivate func displayTurnedOff() {
        endSettings(showsPicture: false)
        perform(brightnessOwner.displayTurnedOff())
    }

    private func releaseBrightness(isOnPurpose: Bool) {
        endSettings(showsPicture: false)
        if isOnPurpose { return perform(brightnessOwner.left()) }
        let time = ReceiverSession.seconds
        brightnessOwner.lost(at: time)
        guard let next = brightnessOwner.nextTime else { return }
        queue.asyncAfter(deadline: .now() + (next - time)) { [weak self] in
            guard let self else { return }
            self.perform(self.brightnessOwner.tick(at: ReceiverSession.seconds))
        }
    }

    private func perform(_ command: BrightnessOwner.Command?) {
        switch command {
        case .begin: brightness?.begin()
        case .end: brightness?.end()
        case nil: break
        }
    }

    private func report(_ message: BrightnessMessage) {
        sessions.filter(\.knowsState).forEach { $0.send(message) }
        // What the user was sent to the settings for.
        if case .state(.off, _) = message { endSettings(showsPicture: true) }
    }

    private func endSettings(showsPicture: Bool) {
        DispatchQueue.main.async { SettingsHelp.shared.end(showsPicture: showsPicture) }
    }
}

/// One connection, from accepting to closing.
private final class ReceiverSession {
    /// A sender may have up to 6 frames under way. Only this many are kept here before decoding, each
    /// up to 44 MB. Nothing more is read meanwhile, so the others wait in the sender.
    private static let mostWaiting = 4
    /// For a Mac that connects and then says nothing. The user's answer may take any time.
    private static let handshakePatience = DispatchTimeInterval.seconds(5)

    private weak var receiver: StreamReceiver?
    private let connection: NWConnection
    private let cable: Cable

    // Only used on `queue`, the queue of the connection.
    private let queue: DispatchQueue
    /// Only an approved Mac may send more.
    private var decoder = MessageDecoder(limit: 4096)
    /// Nil once the Mac is allowed or refused.
    private var approval: ReceiverApproval?
    private var speedTest = SpeedTestAnswer()
    /// The Mac, once it is allowed.
    private var peer: Peer?
    private var display = ConnectedMac.Display.unknown
    private var screen: ScreenStatus?
    /// `picture` has the same on `work`.
    private var visibility = PictureVisibility()
    private var waiting = 0
    private var isReading = false
    private var hasEnded = false
    /// Why this side ends the connection. The other side was told, and whatever still arrives is dropped.
    private var leaving: String?
    private var timer: DispatchSourceTimer?
    private var silence = Silence(from: 0)
    private var toldFeatures: IMacFeatures?
    /// The Mac uses them, so it understands them too.
    private(set) var knowsState = false
    /// The only one for this connection, whatever its mode is. Nil until the Mac is allowed.
    private var input: InputLine?
    /// What the Mac was told last. Nil while it doesn't want to control this iMac, or has no answer yet.
    private var readiness: InputReadiness?
    /// It was `ready` once in this connection.
    private var hasBeenReady = false
    /// Counts the modes of the Mac, so that an answer to an earlier one doesn't go out.
    private var modeCount = 0

    // Only used on `work`, where messages are handled in order.
    private let work = DispatchQueue(label: "dev.lendlight.receiver.work", qos: .userInteractive)
    private let picture: ReceivedPicture
    private var isOver = false
    private var macSleeps = false
    /// Black stays in place of the picture until the Mac wakes.
    private var staysBlack = false

    init(_ connection: NWConnection, cable: Cable, queue: DispatchQueue, smallWindow: Bool, receiver: StreamReceiver) {
        self.connection = connection
        self.cable = cable
        self.queue = queue
        picture = ReceivedPicture(smallWindow: smallWindow)
        self.receiver = receiver
    }

    /// Shows the picture, or the question whether it may.
    var hasScreen: Bool { !hasEnded && (peer != nil || approval?.isAsking == true) }

    var mac: ConnectedMac? {
        guard !hasEnded, let peer else { return nil }
        return .init(id: Identity.id(of: peer.publicKey), name: peer.name, display: display,
                     cannotShow: display == .off && screen == .noPicture,
                     isControlling: readiness == .ready && receiver?.isControlled == true)
    }

    var isAllowed: Bool { peer != nil }
    /// Of the Mac, once it is allowed. Nil after the end.
    var publicKey: Data? { hasEnded || leaving != nil ? nil : peer?.publicKey }
    var isPictureShown: Bool { !hasEnded && visibility.isShown }

    /// The clock for everything here that takes a time.
    static var seconds: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    /// How long this thread really ran.
    private static var threadTime: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    func start() {
        picture.onShown = { [weak self] in self?.send(.ack($0)) }
        picture.onLeave = { [weak self] in
            guard let self else { return }
            self.queue.async { self.request(.hideDisplay) }
        }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard self.cable.carries(self.connection) else {
                    return self.end("it does not come over \(self.cable.name)")
                }
                log("connected: \(self.connection.endpoint)")
                self.startHandshake()
                self.read()
            case .waiting(let error), .failed(let error):
                self.end("\(error)")
            default:
                break
            }
        }
        // False when the cable is pulled, for example.
        connection.viabilityUpdateHandler = { [weak self] in if !$0 { self?.end("the network can't carry it any more") } }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.handshakePatience) { [weak self] in
            guard let self, !self.hasScreen, self.leaving == nil else { return }
            self.end("no handshake within 5 seconds")
        }
    }

    /// Call it on `queue`.
    func end(_ reason: String, isOnPurpose: Bool = false) {
        guard !hasEnded else { return }
        hasEnded = true
        speedTest.takeReport(hasEnded: true).map(logToSystem)
        log("connection closed: \(leaving ?? reason)")
        endInput()
        approval?.withdraw()
        approval = nil
        timer?.cancel()
        connection.cancel()
        work.async {
            self.isOver = true
            self.picture.drop()
        }
        receiver?.ended(self, isOnPurpose: isOnPurpose)
    }

    /// A click of the iMac's user. Call it on `queue`.
    func request(_ mode: ModeMessage) {
        guard !hasEnded, leaving == nil, peer != nil else { return }
        log("the user asks: \(mode)")
        // Doesn't wait for the Mac, so nobody gets stuck behind the picture.
        if mode == .hideDisplay {
            work.async { self.picture.hide() }
            changeVisibility { $0.userHides() }
            receiver?.follow(.display(isOn: false))
        } else {
            work.async { self.picture.allow() }
            visibility.userShows()
        }
        send(Message(type: .mode, payload: mode.encoded()))
    }

    /// The app quits. The Mac connects again when it is back. Call it on `queue`.
    func quit() {
        guard peer != nil, leaving == nil else { return end("the receiver was stopped") }
        endInput()
        send(Message(type: .goodbye, payload: Data()))
        work.async { self.picture.hide() }
        leave("the receiver was stopped", within: .milliseconds(300))
    }

    private func changeVisibility(_ change: (inout PictureVisibility) -> Void) {
        let before = visibility
        change(&visibility)
        // A Mac can also come back without its picture.
        if !visibility.isShown, before.isShown || before.isOn == nil { receiver?.displayTurnedOff() }
    }

    // MARK: Brightness, on `queue`

    func tellFeatures(_ features: IMacFeatures) {
        guard publicKey != nil, features != toldFeatures else { return }
        toldFeatures = features
        send(Message(type: .status, payload: features.encoded()))
    }

    /// True the first time, when the Mac needs the present state.
    func takesState() -> Bool {
        defer { knowsState = true }
        return !knowsState
    }

    func send(_ message: BrightnessMessage) {
        guard !hasEnded, leaving == nil else { return }
        send(Message(type: .brightness, payload: message.encoded()))
    }

    func showSettings(isReadable: Bool) {
        guard let peer else { return }
        log("showing the display settings instead of the picture")
        let onBack = { [weak self] in
            guard let self else { return }
            self.queue.async { self.send(BrightnessMessage.hideSettings) }
        }
        DispatchQueue.main.async { SettingsHelp.shared.show(for: peer.name, comesBack: isReadable, onBack: onBack) }
    }

    // MARK: Input, on `queue`

    /// The Mac wants to control this iMac.
    private func answerInput() {
        let count = modeCount
        // The picture leaves the screen on the main thread.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queue.async {
                guard self.modeCount == count, let key = self.publicKey, let receiver = self.receiver else { return }
                let readiness = receiver.readiness(for: key)
                if readiness == .ready { self.startPlayer(receiver) }
                self.tell(readiness)
                if readiness == .asking { receiver.askForControl(key) }
            }
        }
    }

    private func startPlayer(_ receiver: StreamReceiver) {
        hasBeenReady = true
        receiver.usePlayer()?.start { [weak self] event, nanos in
            guard let self else { return }
            self.queue.async { self.send(event, nanos) }
        }
    }

    private func tell(_ readiness: InputReadiness) {
        log("control of this iMac: \(readiness)")
        self.readiness = readiness
        send(Message(type: .mode, payload: ModeMessage.state(readiness).encoded()))
    }

    /// The mode ends, or the connection. Lets go of everything that the Mac holds down here.
    private func endInput() {
        modeCount += 1
        if readiness == .ready { receiver?.usePlayer()?.stop() }
        if readiness == .asking, let peer { receiver?.stopAsking(peer.publicKey) }
        readiness = nil
    }

    /// The user doesn't allow it, or not any more.
    func stopInput() {
        guard let readiness, publicKey != nil else { return }
        guard readiness == .ready else { return checkInput() }
        receiver?.usePlayer()?.stop()
        send(.stopped, DispatchTime.now().uptimeNanoseconds)
        tell(.stopped)
    }

    /// Tells the Mac when the answer is another one by now. macOS says nothing when the user gives or takes the permission.
    func checkInput() {
        guard let readiness, let key = publicKey, let receiver else { return }
        let now = receiver.readiness(for: key)
        guard now != readiness, now != .refused || readiness != .stopped else { return }
        if readiness == .ready { receiver.usePlayer()?.stop() }
        if now == .ready { startPlayer(receiver) }
        tell(now)
    }

    private func take(_ message: Message, at time: UInt64) throws {
        guard hasBeenReady, let input else { throw WireError.malformed }
        let packet = try input.open(message.payload)
        guard packet.event.isFrom(.sender) else { throw WireError.malformed }
        // What the Mac sent before it heard of another answer is for nobody.
        guard readiness == .ready else { return }
        guard receiver?.usePlayer()?.play(packet, at: time) != false else {
            log("the Mac sends input faster than it can be played")
            throw WireError.malformed
        }
    }

    private func send(_ event: InputEvent, _ nanos: UInt64) {
        guard publicKey != nil, readiness == .ready, let input else { return }
        do {
            send(try input.seal(event, nanos: nanos).message)
        } catch {
            end("cannot encrypt the input")
        }
    }

    // MARK: Messages

    private func send(_ message: Message) {
        connection.send(content: message.encoded(), completion: .idempotent)
    }

    private func startHandshake() {
        guard let receiver else { return }
        approval = ReceiverApproval(identity: receiver.credentials.identity, queue: queue) { [weak receiver] in
            receiver?.wasJustDeclined($0) ?? false
        } send: { [weak self] in
            self?.send($0)
        } finished: { [weak self] in
            self?.finishHandshake($0)
        }
    }

    private func finishHandshake(_ outcome: ReceiverApproval.Outcome) {
        approval = nil
        switch outcome {
        case .allowed(let peer, let keys):
            log("allowed")
            self.peer = peer
            input = InputLine(keys)
            decoder.limit = FramePacket.maxEncodedSize(
                width: PictureView.panel.width, height: PictureView.panel.height, format: .bgr24)
            startHeartbeat()
            work.async { self.picture.macName = peer.name }
            receiver?.allowed(peer)
            receiver?.offerBrightness(to: self)
        case .refused(let reason, let peer):
            if reason == .declined, let peer { receiver?.declined(peer) }
            leave("refused the Mac: \(reason)", within: .seconds(1))
        }
        receiver?.update()
    }

    /// Call it after telling the other side. Closing with unread data resets the connection, and the Mac may
    /// then see only that. So keep reading until the Mac closes, which `read` notices.
    private func leave(_ reason: String, within time: DispatchTimeInterval) {
        leaving = reason
        read()
        queue.asyncAfter(deadline: .now() + time) { [weak self] in self?.end("") }
    }

    private func read() {
        guard !hasEnded, !isReading, leaving != nil || waiting < Self.mostWaiting else { return }
        isReading = true
        // While nothing is read, the Mac can't be heard, so the time starts here.
        silence.heard(at: Self.seconds)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4 << 20) { [weak self] data, _, isComplete, error in
            let time = DispatchTime.now().uptimeNanoseconds
            let cpu = Self.threadTime
            guard let self else { return }
            self.isReading = false
            guard !self.hasEnded else { return }
            do {
                if self.leaving == nil {
                    for message in try data.map({ try self.decoder.append($0) }) ?? [] { try self.pass(message, at: time) }
                    self.speedTest.read(from: Double(time) / 1e9, to: Self.seconds, cpu: Self.threadTime - cpu)
                    self.speedTest.takeReport().map(logToSystem)
                }
            } catch {
                return self.end("bad data: \(error)")
            }
            // Network.framework can report "Network is down" when the other side only closed.
            if let error { return self.end("\(error)") }
            if isComplete { return self.end("the sender closed it") }
            self.read()
        }
    }

    private func pass(_ message: Message, at time: UInt64) throws {
        guard leaving == nil else { return }
        if let approval, let receiver {
            try approval.receive(message, trusted: receiver.credentials.trusted, isBusy: receiver.isBusy(for: self))
            return receiver.update()
        }
        guard peer != nil else { throw WireError.malformed }
        // Answered at once, because the Mac measures the cable with it.
        if let answer = try speedTest.receive(message) { return send(answer) }
        // Not by way of `work`, because every step more takes time. The Mac sends none before it has the answer to its mode.
        if message.type == .input { return try take(message, at: time) }
        waiting += 1
        work.async { [self] in
            var failure: Error?
            do { try handle(message) } catch { failure = error }
            queue.async { [self] in
                waiting -= 1
                if let failure, leaving == nil { end("bad \(message.type): \(failure)") } else { read() }
            }
        }
    }

    private func handle(_ message: Message) throws {
        guard !isOver else { return }
        switch message.type {
        case .frame:
            try picture.show(try FramePacket(decoding: message.payload))
        case .status:
            guard picture.hasMode else { throw WireError.malformed }
            if let screen = try ScreenStatus(decoding: message.payload) { return show(screen) }
            guard let expected = try PictureChecksum(decoding: message.payload) else { return }
            try picture.compare(with: expected)
        case .mode:
            let mode = try ModeMessage(decoding: message.payload)
            try picture.change(to: mode)
            queue.async { [self] in
                guard !hasEnded, leaving == nil else { return }
                log("the Mac's display is \(mode == .display ? "on" : "off")")
                display = mode == .display ? .on : .off
                // The question that the user is reading stays.
                if mode == .input, readiness == .asking {
                    tell(.asking)
                } else {
                    endInput()
                    if mode == .input { answerInput() }
                }
                changeVisibility { $0.macUses(isOn: mode == .display) }
                receiver?.follow(.display(isOn: visibility.isShown))
                receiver?.update()
            }
        case .brightness:
            let brightness = try BrightnessMessage(decoding: message.payload)
            // Only the iMac sends these.
            switch brightness {
            case .state, .changed: throw WireError.malformed
            case .source, .noSource, .step, .showSettings, .hideSettings: break
            }
            guard picture.hasMode else { throw WireError.malformed }
            queue.async { [self] in
                guard !hasEnded, leaving == nil else { return }
                receiver?.receive(brightness, from: self)
            }
        case .heartbeat:
            break
        case .goodbye:
            queue.async { self.end("the sender said goodbye", isOnPurpose: true) }
        default:
            throw WireError.malformed
        }
    }

    /// On `work`.
    private func show(_ screen: ScreenStatus) {
        macSleeps = screen == .asleep
        staysBlack = false
        // Whoever wakes the iMac meanwhile should find its own desktop, not an old picture. This screen goes dark first.
        if macSleeps {
            work.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, !self.isOver, self.macSleeps, !self.staysBlack else { return }
                self.picture.drop()
            }
        }
        queue.async { [self] in
            // After the end, nobody would let the screen go again.
            guard !hasEnded, leaving == nil else { return }
            log("the Mac's screen: \(screen)")
            self.screen = screen
            receiver?.follow(.status(screen))
            if receiver?.standsBy == true {
                work.async {
                    guard !self.isOver, self.macSleeps else { return }
                    self.staysBlack = true
                    self.picture.blacken()
                }
            }
            receiver?.update()
        }
    }

    private func startHeartbeat() {
        // The user's answer may have taken any time.
        silence.heard(at: Self.seconds)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Silence.heartbeatInterval, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.isReading, self.silence.isTooLong(at: Self.seconds) { return self.end("the Mac said nothing for 3 seconds") }
            guard self.leaving == nil else { return }
            self.send(Message(type: .heartbeat, payload: Data()))
            self.checkInput()
            if self.display == .on { self.picture.logStatistics() }
        }
        timer.resume()
        self.timer = timer
    }
}
