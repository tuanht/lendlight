import CableCore
import Metal

/// Draws the picture of a `PictureStore` as large as it fits, with black around it. A picture that fits exactly is copied pixel
/// for pixel, and any other is scaled once.
final class PicturePainter {
    private let exact, scaled: MTLRenderPipelineState
    /// The picture in one format and in its own size, because the tiles can't be scaled each on its own.
    private var whole: MTLTexture?

    /// `library` holds Picture.metal.
    init?(device: MTLDevice, library: MTLLibrary) {
        func pipeline(_ fragment: String) -> MTLRenderPipelineState? {
            let pipeline = MTLRenderPipelineDescriptor()
            pipeline.vertexFunction = library.makeFunction(name: "cover")
            pipeline.fragmentFunction = library.makeFunction(name: fragment)
            pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try? device.makeRenderPipelineState(descriptor: pipeline)
        }
        guard let exact = pipeline("pixel"), let scaled = pipeline("scaled") else { return nil }
        self.exact = exact
        self.scaled = scaled
    }

    /// Returns false when the GPU has no memory for it.
    func draw(_ store: PictureStore, on target: MTLTexture, with command: MTLCommandBuffer) -> Bool {
        let size = store.size
        if size == PixelSize(width: target.width, height: target.height) { return copy(store, to: target, with: command) }
        guard let whole = texture(size, on: command.device), copy(store, to: whole, with: command) else { return false }

        let place = StreamSize.place(size, on: PixelSize(width: target.width, height: target.height))
        guard let encoder = encoder(for: target, .clear, with: command) else { return false }
        encoder.setRenderPipelineState(scaled)
        encoder.setViewport(MTLViewport(originX: Double(place.x), originY: Double(place.y), width: Double(place.width),
                                        height: Double(place.height), znear: 0, zfar: 1))
        encoder.setFragmentTexture(whole, index: 0)
        var placing = SIMD4(Float(place.x), Float(place.y), Float(size.width) / Float(place.width), Float(size.height) / Float(place.height))
        encoder.setFragmentBytes(&placing, length: MemoryLayout.size(ofValue: placing), index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private func copy(_ store: PictureStore, to target: MTLTexture, with command: MTLCommandBuffer) -> Bool {
        guard let encoder = encoder(for: target, .dontCare, with: command) else { return false }
        encoder.setRenderPipelineState(exact)
        store.bind(to: encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private func encoder(for target: MTLTexture, _ loadAction: MTLLoadAction, with command: MTLCommandBuffer) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = loadAction
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        return command.makeRenderCommandEncoder(descriptor: pass)
    }

    private func texture(_ size: PixelSize, on device: MTLDevice) -> MTLTexture? {
        if let whole, whole.width == size.width, whole.height == size.height { return whole }
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.width, height: size.height, mipmapped: false)
        layout.usage = [.renderTarget, .shaderRead]
        layout.storageMode = .private
        whole = device.makeTexture(descriptor: layout)
        return whole
    }
}
