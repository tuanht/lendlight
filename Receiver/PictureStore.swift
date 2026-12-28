import CableCore
import Metal
import os

/// The picture on the GPU: one texture for full color, two for reduced color, and a small one that
/// says for each tile which of them holds it.
///
/// `decode` writes a frame into memory that the GPU can read, and `copy` lets the GPU fetch it into the
/// textures. The GPU keeps its commands in order, so nobody has to wait: a frame is drawn after its
/// copy, and the next copy starts after the drawing.
final class PictureStore {
    /// Decoded, and not in the textures yet.
    struct Frame {
        let number: UInt32
        fileprivate let format: PixelFormat
        fileprivate let tiles: [Int]
        fileprivate let staging: MTLBuffer
    }

    /// One frame decodes while the GPU still copies the one before.
    private static let stagingCount = 2

    /// How large the picture is.
    var size: PixelSize { PixelSize(width: grid.width, height: grid.height) }
    /// How long the GPU copied, called on any thread.
    var onCopied: ((UInt64, UInt64) -> Void)?

    private let grid: TileGrid
    private let commands: MTLCommandQueue
    private let color, luma, chroma, formats: MTLTexture

    /// A staging buffer holds a picture in either format as it lies in the textures, then the formats.
    private let colorStride, lumaStride, chromaStride, chromaStart, formatsStart: Int
    private let free: OSAllocatedUnfairLock<[MTLBuffer]>
    private let freeCount: DispatchSemaphore

    /// The frame whose parts are still arriving. Only used by `decode`, whose calls never overlap.
    private var unfinished: (staging: MTLBuffer, tiles: [Int])?

    /// Only used by `copy` and `checksum`, whose calls never overlap.
    private var formatOfTile: [PixelFormat]

    init?(grid: TileGrid, device: MTLDevice, commands: MTLCommandQueue) {
        self.grid = grid
        self.commands = commands
        let chromaWidth = (grid.width + 1) / 2, chromaHeight = (grid.height + 1) / 2
        colorStride = grid.width * 4
        lumaStride = grid.width
        chromaStride = chromaWidth * 2
        chromaStart = lumaStride * grid.height
        formatsStart = colorStride * grid.height
        formatOfTile = Array(repeating: .bgr24, count: grid.count)

        // Private, so that the GPU of the iMac reads its own memory, not the one of the processor.
        func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int) -> MTLTexture? {
            let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            layout.usage = .shaderRead
            layout.storageMode = .private
            return device.makeTexture(descriptor: layout)
        }
        let stagingSize = formatsStart + grid.count
        let staging = (0 ..< Self.stagingCount).compactMap { _ in
            device.makeBuffer(length: stagingSize, options: .storageModeShared)
        }
        guard staging.count == Self.stagingCount,
              let color = texture(.bgra8Unorm, grid.width, grid.height),
              let luma = texture(.r8Unorm, grid.width, grid.height),
              let chroma = texture(.rg8Unorm, chromaWidth, chromaHeight),
              let formats = texture(.r8Uint, grid.columns, grid.rows) else { return nil }
        self.color = color
        self.luma = luma
        self.chroma = chroma
        self.formats = formats
        free = OSAllocatedUnfairLock(uncheckedState: staging)
        // Not by its first value: it must not be lower than that when it goes, and a connection can end
        // in the middle of a frame.
        freeCount = DispatchSemaphore(value: 0)
        staging.forEach { _ in freeCount.signal() }
    }

    /// Returns the frame once its last part is decoded. Throws when any tile is bad. The picture
    /// changes only with `copy`, which has to follow for every frame, in order.
    /// Waits until the GPU has copied one of the frames before.
    func decode(_ packet: FramePacket) throws -> Frame? {
        var frame = unfinished ?? (nextStaging(), [])
        unfinished = nil
        do {
            try decode(packet, into: frame.staging.contents())
        } catch {
            release(frame.staging)
            throw error
        }
        frame.tiles += packet.tiles.map { Int($0.index) }
        if packet.continues {
            unfinished = frame
            return nil
        }
        return Frame(number: packet.number, format: packet.format, tiles: frame.tiles, staging: frame.staging)
    }

    func copy(_ frame: Frame) {
        let staging = frame.staging
        for tile in frame.tiles { formatOfTile[tile] = frame.format }
        guard let command = commands.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else {
            return release(staging)
        }
        for area in areas(of: frame.tiles) {
            switch frame.format {
            case .bgr24:
                copy(area, from: staging, at: 0, stride: colorStride, pixelSize: 4, to: color, with: blit)
            case .nv12:
                copy(area, from: staging, at: 0, stride: lumaStride, pixelSize: 1, to: luma, with: blit)
                let half = PixelRect(x: area.x / 2, y: area.y / 2, width: (area.width + 1) / 2, height: (area.height + 1) / 2)
                copy(half, from: staging, at: chromaStart, stride: chromaStride, pixelSize: 2, to: chroma, with: blit)
            }
        }
        for (tile, format) in formatOfTile.enumerated() {
            staging.contents().storeBytes(of: format.rawValue, toByteOffset: formatsStart + tile, as: UInt8.self)
        }
        copy(PixelRect(x: 0, y: 0, width: grid.columns, height: grid.rows), from: staging, at: formatsStart, stride: grid.columns,
             pixelSize: 1, to: formats, with: blit)
        blit.endEncoding()
        command.addCompletedHandler { [self] command in
            release(staging)
            onCopied?(UInt64(command.gpuStartTime * 1e9), UInt64(command.gpuEndTime * 1e9))
        }
        command.commit()
    }

    /// Hands the textures to the shader in Picture.metal.
    func bind(to encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentTextures([color, luma, chroma, formats], range: 0 ..< 4)
        var toRGB = YCbCr.toRGB
        encoder.setFragmentBytes(&toRGB, length: MemoryLayout.size(ofValue: toRGB), index: 0)
    }

    /// The hash of what the textures hold after the last copied frame, each tile in the format it was sent in.
    func checksum() -> Data? {
        let reducedStart = colorStride * grid.height
        guard let result = commands.device.makeBuffer(length: reducedStart + chromaStart + chromaStride * chroma.height,
                                                      options: .storageModeShared),
              let command = commands.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return nil }
        for (texture, start, stride) in [(color, 0, colorStride), (luma, reducedStart, lumaStride),
                                         (chroma, reducedStart + chromaStart, chromaStride)] {
            blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                      sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                      to: result, destinationOffset: start, destinationBytesPerRow: stride, destinationBytesPerImage: 0)
        }
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        let bytes = UnsafeRawPointer(result.contents())
        let reduced = NV12Planes(y: bytes + reducedStart, yStride: lumaStride,
                                 cbcr: bytes + reducedStart + chromaStart, cbcrStride: chromaStride)
        return withExtendedLifetime(result) {
            PictureChecksum.hash(grid: grid) { formatOfTile[$0] == .bgr24 ? .bgra(bytes, stride: colorStride) : .nv12(reduced) }
        }
    }

    private func nextStaging() -> MTLBuffer {
        freeCount.wait()
        return free.withLockUnchecked { $0.removeLast() }
    }

    private func release(_ staging: MTLBuffer) {
        free.withLockUnchecked { $0.append(staging) }
        freeCount.signal()
    }

    private func decode(_ packet: FramePacket, into start: UnsafeMutableRawPointer) throws {
        let isBad = OSAllocatedUnfairLock(initialState: false)
        nonisolated(unsafe) let start = start
        // For NV12 with 240 tiles in a part, 2 threads. With 6 on the iMac's 6 cores, receiving a frame took
        // half as long again, and full-screen motion missed 60 frames a second.
        forEachInParallel(packet.tiles.count, atATime: packet.format == .nv12 ? 120 : 8) { i in
            let tile = packet.tiles[i], rect = grid.rect(Int(tile.index))
            do {
                switch packet.format {
                case .bgr24:
                    try TileCodec.decode(tile, rect: rect, into: start, stride: colorStride)
                case .nv12:
                    try NV12Tile.decode(tile, rect: rect, intoY: start, yStride: lumaStride,
                                        cbcr: start + chromaStart, cbcrStride: chromaStride)
                }
            } catch {
                isBad.withLock { $0 = true }
            }
        }
        if isBad.withLock({ $0 }) { throw WireError.malformed }
    }

    /// Joins neighbors in a row, and rows of the same width, because few large copies are faster.
    private func areas(of tiles: [Int]) -> [PixelRect] {
        var spans: [PixelRect] = []
        for tile in tiles {
            let rect = grid.rect(tile)
            if let last = spans.last, last.y == rect.y, last.x + last.width == rect.x {
                spans[spans.count - 1] = PixelRect(x: last.x, y: last.y, width: last.width + rect.width, height: last.height)
            } else {
                spans.append(rect)
            }
        }
        var areas: [PixelRect] = []
        for span in spans {
            if let last = areas.last, last.x == span.x, last.width == span.width, last.y + last.height == span.y {
                areas[areas.count - 1] = PixelRect(x: last.x, y: last.y, width: last.width, height: last.height + span.height)
            } else {
                areas.append(span)
            }
        }
        return areas
    }

    private func copy(_ area: PixelRect, from staging: MTLBuffer, at start: Int, stride: Int, pixelSize: Int,
                      to texture: MTLTexture, with blit: MTLBlitCommandEncoder) {
        blit.copy(from: staging, sourceOffset: start + area.y * stride + area.x * pixelSize, sourceBytesPerRow: stride,
                  sourceBytesPerImage: 0, sourceSize: MTLSize(width: area.width, height: area.height, depth: 1),
                  to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: area.x, y: area.y, z: 0))
    }
}
