import AppKit
import CableCore

/// Gives the picture its place on the iMac: a full-screen space of its own, which goes away with it. One for all
/// connections, because the next picture can come while macOS still takes the last one away.
@MainActor
final class PictureStage {
    static let shared = PictureStage()

    private static let tickInterval: TimeInterval = 0.5

    /// The picture's window is gone, and no other picture waits.
    var onEnd: () -> Void = {}
    /// A question waits for the user, who needs the pointer for the answer.
    var isAsking = false { didSet { window?.isAsking = isAsking } }
    /// The app has to be a regular one, with its Dock icon, until this is false again.
    var isInUse: Bool { order.isInUse }

    private var picture: PictureView?
    private var macName = ""
    private var onLeave: () -> Void = {}
    private var order = FullScreenOrder()
    /// Stays after closing, because macOS still reports the end of full screen to it.
    private var window: PictureWindow?
    /// Only while `order` waits.
    private var timer: Timer?

    private init() {}

    /// `onLeave` is called when the user wants the iMac's own desktop back.
    func show(_ picture: PictureView, of macName: String, isSmall: Bool, onLeave: @escaping () -> Void) {
        self.picture = picture
        self.macName = macName
        self.onLeave = onLeave
        if isSmall { return makeWindow().showSmall() }
        // It may still be entering full screen for the picture before this one.
        window?.show(picture, of: macName)
        handle(.show)
    }

    /// Ends it, unless another picture took its place.
    func remove(_ picture: PictureView) {
        guard picture === self.picture else { return }
        self.picture = nil
        onLeave = {}
        // Nobody should see an old picture until the window is gone.
        window?.removePicture()
        isInUse ? handle(.hide) : window?.close()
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
        if !isInUse { onEnd() }
        watch()
    }

    private func makeWindow() -> PictureWindow {
        let window = PictureWindow()
        window.onLeave = { [weak self] in self?.onLeave() }
        window.onTransition = { [weak self] in self?.handle($0) }
        window.isAsking = isAsking
        if let picture { window.show(picture, of: macName) }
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
