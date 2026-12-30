import AppKit
import CableCore

/// Gives the picture its place on the iMac: a full-screen space of its own, which goes away with it. One for all
/// connections, because the next picture can come while macOS still takes the last one away.
@MainActor
final class PictureStage {
    static let shared = PictureStage()

    private static let tickInterval: TimeInterval = 0.5
    /// How long black waits for the next picture.
    private static let blackTime: TimeInterval = 5

    /// The picture's window is gone, and no other picture waits. The app with a main window needs its own rule.
    var onEnd: () -> Void = { NSApp.setActivationPolicy(.accessory) }
    /// A question waits for the user, who needs the pointer for the answer.
    var isAsking = false { didSet { window?.isAsking = isAsking } }
    /// The app has to be a regular one, with its Dock icon, until this is false again.
    var isInUse: Bool { order.isInUse }

    private var picture: PictureView?
    private var size = PictureView.panel
    private var macName = ""
    private var onLeave: () -> Void = {}
    private var isSmall = false
    /// The user looks at the iMac's desktop for a moment, and the picture comes back.
    private var isAside = false
    /// Black is in place of the picture.
    private var isBlack = false
    private var whenAway: (() -> Void)?
    private var order = FullScreenOrder()
    /// Stays after closing, because macOS still reports the end of full screen to it.
    private var window: PictureWindow?
    /// Only while `order` waits.
    private var timer: Timer?

    private init() {}

    /// `onLeave` is called when the user wants the iMac's own desktop back.
    func show(_ picture: PictureView, _ size: PixelSize, of macName: String, isSmall: Bool, onLeave: @escaping () -> Void) {
        self.picture = picture
        isBlack = false
        self.size = size
        self.macName = macName
        self.onLeave = onLeave
        self.isSmall = isSmall
        guard !isAside else { return }
        if isSmall { return makeWindow().showSmall() }
        // It may still be entering full screen for the picture before this one.
        window?.show(picture, size, of: macName)
        handle(.show)
    }

    /// The picture has another size from now on.
    func resize(_ picture: PictureView, to size: PixelSize) {
        guard picture === self.picture else { return }
        self.size = size
        window?.show(picture, size, of: macName)
    }

    /// Shows black until the picture is removed.
    func blacken(_ picture: PictureView) {
        guard picture === self.picture else { return }
        isBlack = true
        window?.removePicture()
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    /// Ends it, unless another picture took its place. With `staysInPlace`, black stays a moment for the next one, so that the
    /// desktop doesn't show in between.
    func remove(_ picture: PictureView, staysInPlace: Bool = false) {
        guard picture === self.picture else { return }
        self.picture = nil
        // Nobody should see an old picture until the window is gone.
        window?.removePicture()
        guard staysInPlace, isBlack, isInUse else { return leave() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.blackTime) { [weak self] in
            guard let self, self.isBlack, self.picture == nil else { return }
            self.leave()
        }
    }

    private func leave() {
        isBlack = false
        onLeave = {}
        isInUse ? handle(.hide) : window?.close()
    }

    /// Takes the picture off the screen without ending it, and calls `whenAway` when the desktop is there. A picture that
    /// starts meanwhile stays away too.
    func setAside(whenAway: @escaping () -> Void) {
        isAside = true
        guard isInUse else {
            window?.close()
            return whenAway()
        }
        self.whenAway = whenAway
        handle(.hide)
    }

    /// Without `showsPicture`, the picture ends as well.
    func endAside(showsPicture: Bool) {
        guard isAside else { return }
        isAside = false
        whenAway = nil
        guard showsPicture, picture != nil else { return }
        isSmall ? makeWindow().showSmall() : handle(.show)
    }

    /// Nil when the user doesn't see it now.
    var visiblePicture: NSView? {
        guard let window, window.isVisible, window.isOnActiveSpace, !isAside else { return nil }
        return picture
    }

    /// Goes to the picture's space. False without a picture.
    func comeBack() -> Bool {
        guard isInUse, let window, window.isVisible else { return false }
        window.comeToFront()
        return true
    }

    private func handle(_ event: FullScreenOrder.Event) {
        let action = order.handle(event, canMove: Self.canMove, at: ProcessInfo.processInfo.systemUptime)
        if isInUse, NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        switch action {
        case .enter: makeWindow().enterFullScreen()
        case .cover:
            log("full screen doesn't work, so the picture covers the desktop")
            makeWindow().coverDesktop()
        case .close: window?.close()
        case .tellMac: onLeave()
        case nil: break
        }
        if !isInUse {
            onEnd()
            whenAway?()
            whenAway = nil
        }
        watch()
    }

    private func makeWindow() -> PictureWindow {
        let window = PictureWindow()
        // An answer of macOS can be so late that another window has taken the place of this one.
        window.onLeave = { [weak self, weak window] in
            guard let self, let window, window === self.window else { return }
            self.onLeave()
        }
        window.onTransition = { [weak self, weak window] event in
            guard let self, let window, window === self.window else { return }
            self.handle(event)
        }
        window.isAsking = isAsking
        if let picture, !isBlack { window.show(picture, size, of: macName) }
        self.window = window
        return window
    }

    private func watch() {
        guard order.isWaiting else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handle(.tick(isFullScreen: self.window?.styleMask.contains(.fullScreen) == true))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Asks macOS each time, because its reports of locking and waking can be missing.
    private static var canMove: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool != true
            // False while another user is logged in at the screen.
            && session?[kCGSessionOnConsoleKey as String] as? Bool != false
            && NSScreen.builtIn.map { CGDisplayIsAsleep($0.displayID) == 0 } == true
    }
}
