import AppKit
import CableCore
import Metal
import os
import QuartzCore

/// Keeps the picture in a texture and draws it pixel for pixel.
///
/// `apply` decodes on the caller's thread and leaves uploading and drawing to `render`, so the next
/// frame decodes meanwhile. There are two decode buffers for that, used in turn.
///
/// The GPU reads the texture only while it copies it to a drawable, about a millisecond. So before
/// an upload, `render` waits for the last draw to finish instead of alternating between textures,
/// which would need every upload twice.
///
/// Use one view per connection. Set the callbacks before the first `apply`, and call `finish` at the end.
final class PictureView: NSView {
    enum Step {
        /// `waiting` is for the GPU to finish the draw before, `uploading` the copying after that.
        /// `unreported` is until macOS answers a draw without saying when it was shown, and
        /// `repeating` until the draw is repeated because it is not known to be shown.
        case decoding, waiting, uploading, presenting, unreported, repeating
    }

    static let pixelWidth = DisplaySizes.standard.pixelWidth, pixelHeight = DisplaySizes.standard.pixelHeight
    private static let stride = pixelWidth * 4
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

    private let grid = TileGrid(width: pixelWidth, height: pixelHeight)
    private let commands: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let texture: MTLTexture
    private let metalLayer = CAMetalLayer()
    private let render = DispatchQueue(label: "dev.lendlight.receiver.render", qos: .userInteractive)

    // Only used by `apply`, whose calls never overlap.
    private let buffers: [UnsafeMutableRawPointer]
    private var nextBuffer = 0
    private let freeBuffers = DispatchSemaphore(value: 2)

    // Only used on `render`.
    private var lastDraw: MTLCommandBuffer?
    private var uploaded: UInt32 = 0
    private var isFinished = false
    private var redrawRule = RedrawRule()

    private struct Progress {
        var shown: UInt32 = 0, confirmed: UInt32 = 0
        /// The screen is off, or something covers the window.
        var isHidden = false
    }
    private let progress = OSAllocatedUnfairLock(initialState: Progress())

    /// Fails when this Mac has no usable GPU.
    init?(frame: NSRect, device: MTLDevice) {
        let layout = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Self.pixelWidth, height: Self.pixelHeight, mipmapped: false)
        layout.usage = .shaderRead
        layout.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let commands = device.makeCommandQueue(),
              let texture = device.makeTexture(descriptor: layout),
              let library = try? device.makeLibrary(source: Self.shaders, options: nil) else { return nil }
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library.makeFunction(name: "cover")
        pipeline.fragmentFunction = library.makeFunction(name: "pixel")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let state = try? device.makeRenderPipelineState(descriptor: pipeline) else { return nil }
        self.commands = commands
        self.texture = texture
        self.pipeline = state
        buffers = (0 ..< 2).map { _ in .allocate(byteCount: Self.stride * Self.pixelHeight, alignment: 16384) }

        super.init(frame: frame)
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        metalLayer.drawableSize = CGSize(width: Self.pixelWidth, height: Self.pixelHeight)
        metalLayer.isOpaque = true
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        buffers.forEach { $0.deallocate() }
    }

    override func makeBackingLayer() -> CALayer { metalLayer }

    var drawableSize: CGSize { metalLayer.drawableSize }

    override func resetCursorRects() {
        // An empty picture as the pointer needs no bookkeeping, unlike NSCursor.hide.
        addCursorRect(bounds, cursor: NSCursor(image: NSImage(size: NSSize(width: 16, height: 16)), hotSpot: .zero))
    }

    /// Throws before anything of the picture changes when any part of the packet is bad.
    /// Waits while the two frames before this one are still being uploaded.
    /// Never call it on the main thread.
    func apply(_ packet: FramePacket) throws {
        guard packet.width == grid.width, packet.height == grid.height, packet.format == .bgr24 else {
            throw WireError.malformed
        }
        freeBuffers.wait()
        let buffer = buffers[nextBuffer]
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            try decode(packet.tiles, into: buffer)
        } catch {
            freeBuffers.signal()
            throw error
        }
        onStep?(.decoding, start, DispatchTime.now().uptimeNanoseconds)
        nextBuffer = 1 - nextBuffer

        let number = packet.number, areas = areas(of: packet.tiles)
        render.async { [self] in
            upload(areas, from: buffer)
            uploaded = number
            freeBuffers.signal()
            drawAndRepeat(number)
            check(number)
        }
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
            guard uploaded > 0, !isFinished else { return }
            draw(uploaded)
        }
    }

    /// The hash of what the texture holds after the last applied frame.
    func checksum() -> String {
        render.sync {
            if texture.storageMode == .managed {
                // Fetches the GPU's own copy. Without this, getBytes would return what was uploaded.
                let command = commands.makeCommandBuffer(), blit = command?.makeBlitCommandEncoder()
                blit?.synchronize(resource: texture)
                blit?.endEncoding()
                command?.commit()
                command?.waitUntilCompleted()
            }
            let copy = UnsafeMutableRawPointer.allocate(byteCount: Self.stride * grid.height, alignment: 16)
            defer { copy.deallocate() }
            texture.getBytes(copy, bytesPerRow: Self.stride,
                             from: MTLRegionMake2D(0, 0, grid.width, grid.height), mipmapLevel: 0)
            return PictureChecksum.hash(bgra: copy, stride: Self.stride, width: grid.width, height: grid.height)
                .map { String(format: "%02x", $0) }.joined()
        }
    }

    private func decode(_ tiles: [EncodedTile], into buffer: UnsafeMutableRawPointer) throws {
        let isBad = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.concurrentPerform(iterations: tiles.count) { i in
            do {
                try TileCodec.decode(tiles[i], rect: grid.rect(Int(tiles[i].index)), into: buffer, stride: Self.stride)
            } catch {
                isBad.withLock { $0 = true }
            }
        }
        if isBad.withLock({ $0 }) { throw WireError.malformed }
    }

    /// Joins neighbors, because one large upload is cheaper than many small ones.
    private func areas(of tiles: [EncodedTile]) -> [PixelRect] {
        var areas: [PixelRect] = []
        for tile in tiles {
            let rect = grid.rect(Int(tile.index))
            if let last = areas.last, last.y == rect.y, last.x + last.width == rect.x {
                areas[areas.count - 1] = PixelRect(x: last.x, y: last.y, width: last.width + rect.width, height: last.height)
            } else {
                areas.append(rect)
            }
        }
        return areas
    }

    private func upload(_ areas: [PixelRect], from buffer: UnsafeMutableRawPointer) {
        let arrival = DispatchTime.now().uptimeNanoseconds
        lastDraw?.waitUntilCompleted()
        let start = DispatchTime.now().uptimeNanoseconds
        onStep?(.waiting, arrival, start)
        for area in areas {
            texture.replace(region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0,
                            withBytes: buffer + area.y * Self.stride + area.x * 4, bytesPerRow: Self.stride)
        }
        onStep?(.uploading, start, DispatchTime.now().uptimeNanoseconds)
    }

    private func draw(_ number: UInt32) {
        let start = DispatchTime.now().uptimeNanoseconds
        autoreleasepool {
            // Nil after a second without a free drawable. `check` then tries again.
            guard let drawable = metalLayer.nextDrawable(), let command = commands.makeCommandBuffer() else { return }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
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
                if wasHidden { log("the picture is visible again") }
                self.confirm(number)
            }
            command.present(drawable)
            command.commit()
            lastDraw = command
        }
    }

    /// Draws the frame, and again soon if it is not reported as shown. The repeat gets a proper
    /// report, so the sender has its confirmation without waiting for `check`.
    private func drawAndRepeat(_ number: UInt32) {
        let start = DispatchTime.now().uptimeNanoseconds
        draw(number)
        render.asyncAfter(deadline: .now() + Self.repeatDelay) { [weak self] in
            guard let self, !self.isFinished, self.progress.withLock({ $0.shown < number }),
                  self.redrawRule.repeatsSoon(number, newest: self.uploaded) else { return }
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
            guard number == self.uploaded else { return }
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

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 cover(uint id [[vertex_id]]) {
        // One triangle that covers the whole target.
        return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
    }

    fragment float4 pixel(float4 position [[position]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler nearest(coord::pixel, filter::nearest);
        return float4(picture.sample(nearest, position.xy).rgb, 1);
    }
    """
}
