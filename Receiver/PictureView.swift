import AppKit
import CableCore
import Metal
import os
import QuartzCore

/// Draws the picture in a `PictureStore`, pixel for pixel when it has as many as the panel.
///
/// `apply` decodes on the caller's thread and leaves the rest to `render`, so the next frame decodes meanwhile.
///
/// Use one view per connection. Set the callbacks before the first `apply`, and call `finish` at the end.
final class PictureView: NSView {
    enum Step {
        /// `copying` is the time the GPU takes to fetch a decoded frame, and `presenting` the time from
        /// the draw until the frame is on the screen.
        /// `unreported` is until macOS answers a draw without saying when it was shown, and
        /// `repeating` until the draw is repeated because it is not known to be shown.
        case decoding, copying, presenting, unreported, repeating
    }

    /// The pixels of the iMac's screen, and the most that a picture may have.
    static let panel = PixelSize(width: DisplaySizes.standard.pixelWidth, height: DisplaySizes.standard.pixelHeight)
    /// How long a frame may wait for the screen before it is confirmed without having been shown.
    private static let patience = DispatchTimeInterval.milliseconds(500)
    /// How long after a draw it is repeated when macOS has not reported it as shown. After a pause,
    /// macOS needs about 30 ms before it reports times again, so an earlier repeat fails as well.
    private static let repeatDelay = DispatchTimeInterval.milliseconds(50)

    /// The frame is on the screen, or could not be shown in time, for example because the screen
    /// is off. Frames before it may have been skipped. Called on any thread.
    var onPresented: ((UInt32) -> Void)?
    /// Called on any thread with start and end, on the clock of `DispatchTime.uptimeNanoseconds`.
    var onStep: ((Step, UInt64, UInt64) -> Void)?

    private let commands: MTLCommandQueue
    private let painter: PicturePainter
    private let metalLayer = CAMetalLayer()
    private let render = DispatchQueue(label: "dev.lendlight.receiver.render", qos: .userInteractive)

    /// The time spent on the parts of the present frame. Only used by `apply`, whose calls never overlap.
    private var decoding: UInt64 = 0
    /// Where the present frame goes. In a new size, that is a new one, and `store` stays on the screen until the frame is complete.
    private var filling: PictureStore?

    // Only used on `render`.
    private var store: PictureStore?
    /// The number of the frame that `store` holds.
    private var stored: UInt32 = 0
    private var isFinished = false
    private var redrawRule = RedrawRule()
    private var schedule = DrawSchedule(interval: 1_000_000_000 / 60, lead: 5_500_000, shortestLead: 1_500_000)
    /// Set while a draw is planned.
    private var drawTimer: DispatchSourceTimer?

    private struct Progress {
        var shown: UInt32 = 0, confirmed: UInt32 = 0
        /// The screen is off, or something covers the window.
        var isHidden = false
    }
    private let progress = OSAllocatedUnfairLock(initialState: Progress())

    /// Fails when this Mac has no usable GPU.
    init?(frame: NSRect, device: MTLDevice) {
        guard let commands = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let painter = PicturePainter(device: device, library: library) else { return nil }
        self.commands = commands
        self.painter = painter

        super.init(frame: frame)
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        metalLayer.drawableSize = drawableSize
        metalLayer.isOpaque = true
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metalLayer }

    /// Only used on the main thread.
    private(set) var drawableSize = CGSize(width: panel.width, height: panel.height)

    /// Usually the panel's pixels. Another size makes sense only while macOS draws the whole screen in it. Call it on the main thread.
    func draw(in size: PixelSize) {
        let size = CGSize(width: size.width, height: size.height)
        guard size != drawableSize else { return }
        drawableSize = size
        // Never while a frame waits for its drawable, which can take a second. So the main thread doesn't wait for it.
        render.async { [self] in
            // This thread has no run loop that would end a transaction.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.drawableSize = size
            CATransaction.commit()
        }
        redraw()
    }

    /// Off, so that the pointer doesn't cover the picture. Set it again when macOS may have changed the pointer meanwhile.
    var showsPointer = false {
        didSet {
            if showsPointer != oldValue { window?.invalidateCursorRects(for: self) }
            // The new rectangles count only after the next movement.
            (showsPointer ? .arrow : Self.noPointer).set()
        }
    }

    /// An empty picture as the pointer needs no bookkeeping, unlike NSCursor.hide.
    private static let noPointer = NSCursor(image: NSImage(size: NSSize(width: 16, height: 16)), hotSpot: .zero)

    override func resetCursorRects() {
        if !showsPointer { addCursorRect(bounds, cursor: Self.noPointer) }
    }

    /// The picture changes when the last part of a frame is applied. Throws before that when any part is bad.
    /// `FrameOrder` has to accept the packet first, because a picture in a new size has nothing to keep.
    /// Waits while the GPU still copies the frames before this one.
    /// Never call it on the main thread.
    func apply(_ packet: FramePacket) throws {
        let store = try store(for: PixelSize(width: packet.width, height: packet.height))
        let start = DispatchTime.now().uptimeNanoseconds
        // Otherwise the memory of a store that is no longer used could stay until the pool of this thread is emptied.
        let decoded = try autoreleasepool { try store.decode(packet) }
        decoding += DispatchTime.now().uptimeNanoseconds - start
        guard let frame = decoded else { return }
        onStep?(.decoding, 0, decoding)
        decoding = 0
        render.async { [self] in
            self.store = store
            // The command holds the textures, and the pool of this thread may be emptied much later.
            autoreleasepool { store.copy(frame) }
            stored = frame.number
            planDraw()
            check(frame.number)
        }
    }

    private func store(for size: PixelSize) throws -> PictureStore {
        if let filling {
            if filling.size == size { return filling }
            // Each takes up to 200 MB. Without this, a Mac that keeps changing the size would pile them up while `render` waits
            // for a drawable. Afterwards `render` holds only this one.
            render.sync {}
        }
        let new = autoreleasepool {
            PictureStore(grid: TileGrid(width: size.width, height: size.height), device: commands.device, commands: commands)
        }
        guard let store = new else { throw NoGraphics() }
        store.onCopied = { [weak self] in self?.onStep?(.copying, $0, $1) }
        filling = store
        return store
    }

    /// Stops drawing. AppKit wants a view released on the main thread, so this keeps the view until
    /// nothing in the background can hold it any more.
    func finish() {
        render.async { [self] in
            isFinished = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withExtendedLifetime(self) {} }
        }
    }

    /// Draws the last picture again. Frames drawn while the window was covered are lost.
    func redraw() {
        render.async { [self] in
            guard stored > 0, !isFinished else { return }
            draw(stored)
        }
    }

    /// The hash of the picture after the last applied frame.
    func checksum() -> Data? {
        render.sync { store?.checksum() }
    }

    private func draw(_ number: UInt32) {
        let start = DispatchTime.now().uptimeNanoseconds
        autoreleasepool {
            // Nil after a second without a free drawable. `check` then tries again.
            guard let store, let drawable = metalLayer.nextDrawable(), let command = commands.makeCommandBuffer(),
                  painter.draw(store, on: drawable.texture, with: command) else { return }
            drawable.addPresentedHandler { [weak self] drawable in
                guard let self else { return }
                // 0 means not presented or skipped, says Apple. But the first frame after about a
                // second without any gets 0 too, although it appears.
                guard drawable.presentedTime > 0 else {
                    self.onStep?(.unreported, start, DispatchTime.now().uptimeNanoseconds)
                    return
                }
                self.onStep?(.presenting, start, UInt64(drawable.presentedTime * 1e9))
                let wasHidden = self.progress.withLock { progress in
                    progress.shown = max(progress.shown, number)
                    defer { progress.isHidden = false }
                    return progress.isHidden
                }
                let shown = UInt64(drawable.presentedTime * 1e9)
                self.render.async { self.schedule.shown(at: shown, drawnAt: start) }
                if wasHidden { log("the picture is visible again") }
                self.confirm(number)
            }
            command.present(drawable)
            command.commit()
            schedule.drawn(at: start)
        }
    }

    /// Draws the stored frame at the right time. Until then, a newer one can take its place.
    private func planDraw() {
        guard drawTimer == nil else { return }
        let now = DispatchTime.now().uptimeNanoseconds, time = schedule.timeToDraw(at: now)
        guard time > now else { return drawAndRepeat(stored) }
        // Strict, because a millisecond late can miss the refresh.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: render)
        timer.schedule(deadline: DispatchTime(uptimeNanoseconds: time), leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.drawTimer = nil
            if !self.isFinished { self.drawAndRepeat(self.stored) }
        }
        drawTimer = timer
        timer.resume()
    }

    /// Draws the frame, and again soon if it is not reported as shown. The repeat gets a proper
    /// report, so the sender has its confirmation without waiting for `check`.
    private func drawAndRepeat(_ number: UInt32) {
        let start = DispatchTime.now().uptimeNanoseconds
        draw(number)
        render.asyncAfter(deadline: .now() + Self.repeatDelay) { [weak self] in
            guard let self, !self.isFinished, self.progress.withLock({ $0.shown < number }),
                  self.redrawRule.repeatsSoon(number, newest: self.stored) else { return }
            self.onStep?(.repeating, start, DispatchTime.now().uptimeNanoseconds)
            self.drawAndRepeat(number)
        }
    }

    /// Without this, a screen that is off would stop the sender for good, and the last frame would
    /// be missing once the screen is on again.
    private func check(_ number: UInt32) {
        render.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, !self.isFinished else { return }
            let (isMissing, isNew) = self.progress.withLock { progress in
                guard progress.shown < number else { return (false, false) }
                defer { progress.isHidden = true }
                return (true, !progress.isHidden)
            }
            guard isMissing else { return }
            if isNew { log("frame \(number) was not shown: the screen is off or the window is covered") }
            self.confirm(number)
            guard number == self.stored else { return }
            self.draw(number)
            self.check(number)
        }
    }

    private func confirm(_ number: UInt32) {
        let isNew = progress.withLock { progress in
            guard number > progress.confirmed else { return false }
            progress.confirmed = number
            return true
        }
        if isNew { onPresented?(number) }
    }
}

/// This Mac has no usable GPU, or too little memory on it.
struct NoGraphics: Error {}
