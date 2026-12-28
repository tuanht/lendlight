import AppKit
import CableCore
import os

/// The picture of one Mac and its window. It appears and disappears as the Mac's `mode` messages say, and always
/// starts with a keyframe. Use it on one queue only, but not on the main one.
final class ReceivedPicture: @unchecked Sendable {
    /// The frame was shown, and all before it. Called on any thread.
    var onShown: ((UInt32) -> Void)?
    /// The user wants the iMac's own desktop back. Called on the main thread.
    var onLeave: (() -> Void)?
    /// As the Mac sent it.
    var macName = ""

    private let smallWindow: Bool

    private var visibility = PictureVisibility()
    var hasMode: Bool { visibility.isOn != nil }
    private var picture: PictureView?
    private var order = FrameOrder()
    private var lastNumber: UInt32 = 0

    // Only used on the main thread.
    private var window: PictureWindow?

    private struct Statistics {
        var frames = 0, tiles = 0
        var decoding = Durations(), copying = Durations(), presenting = Durations()
        var unreported = Durations(), repeats = 0
    }
    private let statistics = OSAllocatedUnfairLock(initialState: Statistics())

    init(smallWindow: Bool) {
        self.smallWindow = smallWindow
    }

    func change(to mode: ModeMessage) throws {
        switch mode {
        case .display, .idle:
            drop()
            visibility.macUses(isOn: mode == .display)
        // Only the iMac sends these.
        case .showDisplay, .hideDisplay:
            throw WireError.malformed
        }
    }

    /// Returns the iMac's desktop at once. Tell the Mac as well. What it still sends is dropped.
    func hide() {
        visibility.userHides()
        drop()
    }

    /// The user wants to see it. Tell the Mac as well, which then starts it.
    func allow() {
        visibility.userShows()
    }

    /// Takes the picture off the screen and forgets it. The next frame has to be a keyframe again.
    func drop() {
        picture?.finish()
        picture = nil
        order = FrameOrder()
        lastNumber = 0
        DispatchQueue.main.async {
            self.window?.close()
            self.window = nil
        }
    }

    func show(_ packet: FramePacket) throws {
        guard visibility.isOn == true else { throw WireError.malformed }
        guard visibility.isShown else { return }
        try order.accept(packet)
        let picture = try self.picture ?? makePicture()
        self.picture = picture
        try picture.apply(packet)
        statistics.withLock { $0.tiles += packet.tiles.count }
        guard order.isComplete else { return }
        // Only now, so that bad data never covers the screen.
        if lastNumber == 0 { DispatchQueue.main.async { [macName] in self.openWindow(with: picture, of: macName) } }
        lastNumber = packet.number
    }

    func compare(with expected: PictureChecksum) throws {
        guard visibility.isOn != true || visibility.isShown else { return }
        // The hash belongs to the picture after exactly this frame.
        guard let picture, order.isComplete, expected.number == lastNumber else { throw WireError.malformed }
        let isEqual = picture.checksum() == expected.hash
        log("frame \(expected.number): \(isEqual ? "match" : "MISMATCH")")
    }

    /// Call it once a second, on any thread.
    func logStatistics() {
        let second = statistics.withLock { statistics in
            defer { statistics = Statistics() }
            return statistics
        }
        log("\(second.frames) fps, \(second.tiles) tiles, median / highest: decoding \(second.decoding.text), "
            + "copying to the GPU \(second.copying.text), presenting \(second.presenting.text), "
            + "drawn again \(second.repeats) times, answer without a time \(second.unreported.text)")
    }

    private func makePicture() throws -> PictureView {
        let picture = DispatchQueue.main.sync {
            MTLCreateSystemDefaultDevice().flatMap {
                PictureView(frame: NSRect(x: 0, y: 0, width: 960, height: 540), device: $0)
            }
        }
        guard let picture else { throw NoGraphics() }
        picture.onPresented = { [weak self] in self?.onShown?($0) }
        picture.onStep = { [weak self] step, start, end in
            self?.statistics.withLock {
                switch step {
                case .decoding: $0.decoding.add(from: start, to: end)
                case .copying: $0.copying.add(from: start, to: end)
                case .unreported: $0.unreported.add(from: start, to: end)
                case .repeating: $0.repeats += 1
                case .presenting:
                    $0.presenting.add(from: start, to: end)
                    $0.frames += 1
                }
            }
        }
        return picture
    }

    @MainActor
    private func openWindow(with picture: PictureView, of macName: String) {
        let window = PictureWindow(picture: picture, macName: macName, isSmall: smallWindow)
        self.window = window
        window.onLeave = { [weak self] in self?.onLeave?() }
        window.show()
    }
}

private struct NoGraphics: Error {}
