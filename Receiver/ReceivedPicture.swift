import AppKit
import CableCore
import os

/// The picture of one Mac. It appears and disappears as the Mac's `mode` messages say, and always starts with a keyframe.
/// Use it on one queue only, but not on the main one.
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
    private var order = FrameOrder(panel: PictureView.panel)
    private var lastNumber: UInt32 = 0
    /// Of the picture on the screen.
    private var size: PixelSize?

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
        case .display, .idle, .input:
            drop(staysInPlace: mode == .display)
            visibility.macUses(isOn: mode == .display)
        // Only the iMac sends these.
        case .showDisplay, .hideDisplay, .state:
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

    /// Shows black in place of the picture, which keeps its space until `drop`.
    func blacken() {
        guard let picture else { return }
        DispatchQueue.main.async { PictureStage.shared.blacken(picture) }
    }

    /// Takes the picture off the screen and forgets it. The next frame has to be a keyframe again. With `staysInPlace`, black
    /// waits a moment for the next picture.
    func drop(staysInPlace: Bool = false) {
        if let picture {
            picture.finish()
            DispatchQueue.main.async { PictureStage.shared.remove(picture, staysInPlace: staysInPlace) }
        }
        picture = nil
        order = FrameOrder(panel: PictureView.panel)
        lastNumber = 0
        size = nil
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
        let packetSize = PixelSize(width: packet.width, height: packet.height), isFirst = size == nil
        if packetSize != size {
            size = packetSize
            DispatchQueue.main.async { [weak self, macName, smallWindow] in
                guard isFirst else { return PictureStage.shared.resize(picture, to: packetSize) }
                PictureStage.shared.show(picture, packetSize, of: macName, isSmall: smallWindow) { self?.onLeave?() }
            }
        }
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
}
