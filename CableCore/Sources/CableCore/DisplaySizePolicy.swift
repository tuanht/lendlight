import CoreGraphics
import Foundation

/// What macOS shows on the virtual display, in any of its sizes.
public struct ShownSize: Equatable, Sendable {
    public let points: PixelSize
    public let pixels: PixelSize

    public init(points: PixelSize, pixels: PixelSize) {
        self.points = points
        self.pixels = pixels
    }

    public var isRetina: Bool { pixels.width == 2 * points.width && pixels.height == 2 * points.height }
}

/// Decides which size the virtual display gets, and which one is captured and saved.
/// macOS doesn't say who changed a size, so the time decides: soon after a disturbance it was macOS, later the user.
/// All times are in seconds, on a clock that never goes back.
public struct DisplaySizePolicy: Sendable {
    public enum Event: Equatable, Sendable {
        /// The display was created, the Mac woke, or another screen came, went or changed its mirroring.
        /// A size change alone is not a disturbance.
        case disturbed
        /// The present size. It may be reported again without a change.
        case shows(ShownSize)
    }

    public enum Command: Equatable, Sendable {
        case select(DisplaySize)
        case capture(ShownSize)
        case save(DisplaySize)
    }

    /// How long after a disturbance macOS may still change the size by itself.
    static let settlingTime: TimeInterval = 5
    private static let maxTries = 5

    private let offered: [DisplaySize]
    private var wanted: DisplaySize
    private var disturbedAt: TimeInterval?
    /// Since the last disturbance.
    private var tries = 0
    private var lastShown: ShownSize?
    private var captured: ShownSize?

    public init(saved: DisplaySize?, offered: [DisplaySize]) {
        self.offered = offered
        let size = saved ?? DisplaySizes.standard
        wanted = offered.contains(size) ? size : offered.min { abs($0.width - size.width) < abs($1.width - size.width) } ?? size
    }

    public mutating func handle(_ event: Event, at time: TimeInterval) -> [Command] {
        switch event {
        case .disturbed:
            disturbedAt = time
            tries = 0
            return []
        case .shows(let size):
            return shows(size, isSettling: disturbedAt.map { time < $0 + Self.settlingTime } ?? false)
        }
    }

    private mutating func shows(_ size: ShownSize, isSettling: Bool) -> [Command] {
        // Before the first report and the first disturbance, nobody knows who chose the size.
        let hasChanged = lastShown != nil && size != lastShown && disturbedAt != nil
        lastShown = size
        let offeredSize = offeredSize(of: size)
        if isSettling, offeredSize != wanted, tries < Self.maxTries {
            tries += 1
            return [.select(wanted)]
        }
        guard size != captured else { return [] }
        captured = size
        // A size that stayed since the 5 seconds is macOS's, not the user's. The wanted one can stand in for a saved
        // one that this Mac doesn't offer, and must not replace it.
        guard !isSettling, hasChanged, let offeredSize, offeredSize != wanted else { return [.capture(size)] }
        wanted = offeredSize
        return [.capture(size), .save(offeredSize)]
    }

    /// Nil for a size that isn't offered, or not in Retina.
    private func offeredSize(of shown: ShownSize) -> DisplaySize? {
        guard shown.isRetina else { return nil }
        return offered.first { $0.width == shown.points.width && $0.height == shown.points.height }
    }
}

extension ShownSize {
    public init(_ mode: CGDisplayMode) {
        self.init(points: PixelSize(width: mode.width, height: mode.height),
                  pixels: PixelSize(width: mode.pixelWidth, height: mode.pixelHeight))
    }
}
