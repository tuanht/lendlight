import CableCore
import CoreMedia
import CoreVideo
import IOSurface
import os
import ScreenCaptureKit

/// One new picture of the screen.
///
/// `sample` keeps the picture valid: ScreenCaptureKit draws into the surface again only after the
/// last copy of this struct is gone. Keeping `surface` alone is not enough. The stream has
/// `ScreenCapture.queueDepth` surfaces, 5, so hold at most 4 frames at a time, counting the one in
/// `onFrame`. With all 5 held, the capture stalls.
struct CapturedFrame {
    let surface: IOSurface
    let format: PixelFormat
    /// The changed areas in pixels of `surface`, inside its bounds.
    let dirty: [PixelRect]
    /// When macOS shows the frame, on the clock of `DispatchTime.uptimeNanoseconds`. That can be up to
    /// a refresh after it delivered it.
    let captureNanos: UInt64
    let deliveredNanos: UInt64
    let sample: CMSampleBuffer

    /// Hands over the pixels, readable by the processor until `body` returns.
    func withPixels<T>(_ body: (PicturePixels) throws -> T) rethrows -> T {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        switch format {
        case .bgr24:
            return try body(.bgra(UnsafeRawPointer(IOSurfaceGetBaseAddress(surface)), stride: IOSurfaceGetBytesPerRow(surface)))
        case .nv12:
            func plane(_ index: Int) -> (UnsafeRawPointer, Int) {
                (UnsafeRawPointer(IOSurfaceGetBaseAddressOfPlane(surface, index)), IOSurfaceGetBytesPerRowOfPlane(surface, index))
            }
            let (y, yStride) = plane(0), (cbcr, cbcrStride) = plane(1)
            return try body(.nv12(NV12Planes(y: y, yStride: yStride, cbcr: cbcr, cbcrStride: cbcrStride)))
        }
    }
}

/// Captures one display. Needs the Screen Recording permission.
///
/// After `stop` returns, no callback is running and none comes any more, not even for samples
/// that were already waiting. A `stop` during `start` ends the stream as soon as it exists, and
/// `start` then throws `Failure.stopped`. After `stop` or `onStop` it can be started again.
///
/// To stop from a callback, use `Task { await capture.stop() }`. Don't make the callback wait for
/// that task: `stop` waits until the callback has returned.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    static let queueDepth = 5

    enum Failure: Error {
        case displayNotFound(CGDirectDisplayID)
        case alreadyStarted
        /// The capture was stopped, or macOS ended it, before `start` was done.
        case stopped
    }

    // Set these before `start`. All are called on `queue`, one call at a time and in order.
    /// Only complete frames.
    var onFrame: ((CapturedFrame) -> Void)?
    /// macOS ended the capture.
    var onStop: ((Error) -> Void)?
    /// Every sample with its status, before `onFrame`. For tests.
    var onSample: ((CMSampleBuffer, SCFrameStatus) -> Void)?

    private let displayID: CGDirectDisplayID
    private let queue = DispatchQueue(label: "dev.lendlight.sender.capture", qos: .userInteractive)
    /// The current start. A callback runs only for its stream, so clearing this ends them all.
    private let current = OSAllocatedUnfairLock<Session?>(initialState: nil)

    /// One start of the capture. `stream` is protected by the lock of `current`.
    private final class Session: @unchecked Sendable {
        var stream: SCStream?
        /// Of the last frame. Only used on `queue`.
        var lastFormat: PixelFormat?
    }

    private static let pixelFormats: [PixelFormat: OSType] = [
        .bgr24: kCVPixelFormatType_32BGRA, .nv12: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    ]

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    func start() async throws {
        let session = Session()
        let isFirst = current.withLock { current in
            guard current == nil else { return false }
            current = session
            return true
        }
        guard isFirst else { throw Failure.alreadyStarted }
        do {
            let stream = try await makeStream()
            let isWanted = current.withLock { current in
                guard current === session else { return false }
                session.stream = stream
                return true
            }
            guard isWanted else { throw Failure.stopped }
            try await stream.startCapture()
            guard current.withLock({ $0 === session }) else {
                // `stop` may have come too early for this stream.
                try? await stream.stopCapture()
                throw Failure.stopped
            }
        } catch {
            let wasStopped = current.withLock { current in
                guard current === session else { return true }
                current = nil
                return false
            }
            throw wasStopped ? Failure.stopped : error
        }
    }

    func stop() async {
        let stream = current.withLock { current in
            defer { current = nil }
            return current?.stream
        }
        // This fails only when the capture has already ended or has not begun yet.
        try? await stream?.stopCapture()
        // A callback that was running has returned once this block runs. Later ones see no session.
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    /// Lets macOS deliver the picture in another format. A few frames in the old one can still follow.
    /// Every start begins with `.bgr24`. Wait for one change before asking for the next.
    func setFormat(_ format: PixelFormat) async throws {
        guard let stream = current.withLock({ $0?.stream }) else { throw Failure.stopped }
        try await stream.updateConfiguration(Self.configuration(format))
    }

    private static func configuration(_ format: PixelFormat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = DisplaySizes.standard.pixelWidth
        configuration.height = DisplaySizes.standard.pixelHeight
        configuration.pixelFormat = pixelFormats[format]!
        if format == .nv12 { configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2 }
        configuration.colorSpaceName = CGColorSpace.displayP3
        // The screen has 60 a second. With an interval of exactly that, macOS leaves out about 3 of them.
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        configuration.queueDepth = queueDepth
        configuration.showsCursor = true
        return configuration
    }

    private func makeStream() async throws -> SCStream {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Failure.displayNotFound(displayID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: Self.configuration(.bgr24), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let session = current.withLock({ $0?.stream === stream ? $0 : nil }), let info = Self.info(of: sample),
              let status = (info[.status] as? Int).flatMap(SCFrameStatus.init) else { return }
        onSample?(sample, status)
        guard status == .complete, let buffer = sample.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let format = Self.pixelFormats.first(where: { $0.value == CVPixelBufferGetPixelFormatType(buffer) })?.key
        else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        // Without a list of changes, all of it may have changed. In the first frame after a start or in
        // another format, macOS lists nothing, although the screen can have changed meanwhile.
        let listed = session.lastFormat == format ? Self.deliveredRects(info) : nil
        session.lastFormat = format
        let dirty = listed?.compactMap { Self.pixels(delivered: $0, width: width, height: height) }
            ?? [PixelRect(x: 0, y: 0, width: width, height: height)]
        onFrame?(CapturedFrame(
            surface: unsafeBitCast(surface, to: IOSurface.self), // The two types are toll-free bridged.
            format: format,
            dirty: dirty,
            captureNanos: machNanos(info[.displayTime] as? UInt64 ?? mach_absolute_time()),
            deliveredNanos: DispatchTime.now().uptimeNanoseconds,
            sample: sample))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            let wasCurrent = self.current.withLock { current in
                guard current?.stream === stream else { return false }
                current = nil
                return true
            }
            if wasCurrent { self.onStop?(error) }
        }
    }

    static func info(of sample: CMSampleBuffer) -> [SCStreamFrameInfo: Any]? {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
        return (attachments as? [[SCStreamFrameInfo: Any]])?.first
    }

    /// The dirty rectangles as macOS gives them, or nil if there are none or one is unreadable.
    static func deliveredRects(_ info: [SCStreamFrameInfo: Any]) -> [CGRect]? {
        guard let values = info[.dirtyRects] as? [Any] else { return nil }
        let rects = values.compactMap(rect)
        return rects.count == values.count ? rects : nil
    }

    /// Reads both forms a rectangle can have in a frame's attachments.
    static func rect(_ value: Any) -> CGRect? {
        if let value = value as? NSValue { return value.rectValue }
        guard let dictionary = value as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dictionary)
    }

    /// Delivered rectangles are in pixels of the surface, at every size of the display.
    private static func pixels(delivered rect: CGRect, width: Int, height: Int) -> PixelRect? {
        let inside = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !inside.isEmpty else { return nil }
        return PixelRect(x: Int(inside.minX), y: Int(inside.minY), width: Int(inside.width), height: Int(inside.height))
    }
}

private let machTimebase: mach_timebase_info_data_t = {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    return timebase
}()

/// Converts Mach time to nanoseconds.
func machNanos(_ time: UInt64) -> UInt64 {
    time * UInt64(machTimebase.numer) / UInt64(machTimebase.denom)
}
