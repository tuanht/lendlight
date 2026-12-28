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
    let size: PixelSize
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
        /// The capture goes on in the old one.
        case formatRefused(Error)
    }

    // Set these before `start`. All are called on `queue`, one call at a time and in order.
    /// Only complete frames.
    var onFrame: ((CapturedFrame) -> Void)?
    /// macOS ended the capture.
    var onStop: ((Error) -> Void)?
    /// Every sample with its status, before `onFrame`.
    var onSample: ((CMSampleBuffer, SCFrameStatus) -> Void)?

    private let displayID: CGDirectDisplayID
    private let queue = DispatchQueue(label: "dev.lendlight.sender.capture", qos: .userInteractive)
    /// The current start. A callback runs only for its stream, so clearing this ends them all.
    private let current = OSAllocatedUnfairLock<Session?>(initialState: nil)

    /// One start of the capture. All of it is protected by the lock of `current`.
    private final class Session: @unchecked Sendable {
        var stream: SCStream?
        var order = CaptureOrder()
        var format = PixelFormat.bgr24
        var drawn, sent: PixelSize

        init(drawn: PixelSize, sent: PixelSize) {
            self.drawn = drawn
            self.sent = sent
        }

        var configuration: SCStreamConfiguration { ScreenCapture.configuration(format, sent) }
    }

    /// How long a new size may take until a frame comes. A still screen may bring none.
    private static let sizePatience: TimeInterval = 0.5

    private static let pixelFormats: [PixelFormat: OSType] = [
        .bgr24: kCVPixelFormatType_32BGRA, .nv12: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    ]

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    /// `drawn` are the pixels that the display has now, and `sent` those that the frames get.
    func start(drawn: PixelSize, sent: PixelSize) async throws {
        let session = Session(drawn: drawn, sent: sent)
        let isFirst = current.withLock { current in
            guard current == nil else { return false }
            current = session
            return true
        }
        guard isFirst else { throw Failure.alreadyStarted }
        do {
            try await startStream(for: session)
        } catch {
            let wasStopped = current.withLock { current in
                guard current === session else { return true }
                current = nil
                return false
            }
            throw wasStopped ? Failure.stopped : error
        }
    }

    /// Starts a stream, in place of the one that `session` may have.
    private func startStream(for session: Session) async throws {
        let stream = try await makeStream(current.withLock { _ in session.configuration })
        let (isWanted, old) = current.withLock { current -> (Bool, SCStream?) in
            guard current === session else { return (false, nil) }
            defer {
                session.stream = stream
                session.order = CaptureOrder()
            }
            return (true, session.stream)
        }
        guard isWanted else { throw Failure.stopped }
        // This fails only when it has ended by itself.
        try? await old?.stopCapture()
        try await stream.startCapture()
        guard current.withLock({ $0 === session }) else {
            // `stop` may have come too early for this stream.
            try? await stream.stopCapture()
            throw Failure.stopped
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
    /// Every start begins with `.bgr24`. Wait for one change, also of the size, before asking for the next.
    func setFormat(_ format: PixelFormat) async throws {
        let (_, stream, configuration) = try change { $0.format = format }
        do { try await stream.updateConfiguration(configuration) } catch { throw Failure.formatRefused(error) }
    }

    /// Follows the display to another size, as in `start`. Frames of the old size are dropped from now on, and the next one
    /// counts as changed everywhere. Returns when that one came, or when the capture was started again for it.
    func setSize(drawn: PixelSize, sent: PixelSize) async throws {
        let (session, stream, configuration) = try change {
            $0.drawn = drawn
            $0.sent = sent
            $0.order.change(to: sent)
        }
        do {
            // The filter holds the display as it was when it was made, also its size.
            try await stream.updateContentFilter(makeFilter())
            try await stream.updateConfiguration(configuration)
        } catch {
            throw current.withLock { $0 === session } ? error : Failure.stopped
        }
        // Behind the frames that wait there, because those are from before.
        await withCheckedContinuation { done in
            queue.async { [current] in
                current.withLock { _ in session.order.changed() }
                done.resume()
            }
        }
        let end = ContinuousClock.now + .seconds(Self.sizePatience)
        while current.withLock({ $0 === session && session.order.isWaiting }) {
            guard ContinuousClock.now < end else {
                log("no frame in the new size yet, starting the capture again")
                return try await startStream(for: session)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func change(_ body: @Sendable (Session) -> Void) throws -> (Session, SCStream, SCStreamConfiguration) {
        let changed = current.withLockUnchecked { current -> (Session, SCStream, SCStreamConfiguration)? in
            guard let session = current, let stream = session.stream else { return nil }
            body(session)
            return (session, stream, session.configuration)
        }
        guard let changed else { throw Failure.stopped }
        return changed
    }

    private static func configuration(_ format: PixelFormat, _ size: PixelSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.pixelFormat = pixelFormats[format]!
        if format == .nv12 { configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2 }
        configuration.colorSpaceName = CGColorSpace.displayP3
        // The screen has 60 a second. With an interval of exactly that, macOS leaves out about 3 of them.
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        configuration.queueDepth = queueDepth
        configuration.showsCursor = true
        return configuration
    }

    private func makeFilter() async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Failure.displayNotFound(displayID)
        }
        return SCContentFilter(display: display, excludingWindows: [])
    }

    private func makeStream(_ configuration: SCStreamConfiguration) async throws -> SCStream {
        let stream = SCStream(filter: try await makeFilter(), configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, isCurrent(stream), let info = Self.info(of: sample),
              let status = (info[.status] as? Int).flatMap(SCFrameStatus.init) else { return }
        onSample?(sample, status)
        guard status == .complete, let buffer = sample.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let format = Self.pixelFormats.first(where: { $0.value == CVPixelBufferGetPixelFormatType(buffer) })?.key
        else { return }
        let size = PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let (use, drawn) = current.withLock { current -> (CaptureOrder.Use, PixelSize) in
            guard let session = current, session.stream === stream else { return (.drop, size) }
            return (session.order.frame(size, format), session.drawn)
        }
        guard use != .drop else { return }
        // Without a list of changes, all of it may have changed.
        let listed = use == .listed ? Self.deliveredRects(info) : nil
        onFrame?(CapturedFrame(
            surface: unsafeBitCast(surface, to: IOSurface.self), // The two types are toll-free bridged.
            size: size,
            format: format,
            dirty: listed.map { StreamSize.changed($0, drawn: drawn, sent: size) }
                ?? [PixelRect(x: 0, y: 0, width: size.width, height: size.height)],
            captureNanos: machNanos(info[.displayTime] as? UInt64 ?? mach_absolute_time()),
            deliveredNanos: DispatchTime.now().uptimeNanoseconds,
            sample: sample))
    }

    private func isCurrent(_ stream: SCStream) -> Bool {
        current.withLock { $0?.stream === stream }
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
