import CoreGraphics

/// Where the iMac's picture last touched another screen of this Mac. The pointer goes over there while the display is off.
public struct SharedEdge: Equatable, Sendable {
    /// A screen of this Mac, in the coordinates of `CGEvent`, with y downwards.
    public struct Screen: Equatable, Sendable {
        /// Stays the same when macOS gives the screen another number.
        public let id: String
        public let frame: CGRect

        public init(id: String, frame: CGRect) {
            self.id = id
            self.frame = frame
        }
    }

    /// Of `screen`, not of the iMac's picture.
    public let edge: ScreenEdge
    public let screen: String
    /// The part that was touched, measured along the edge, which goes from 0 to 1.
    public let start, end: Double

    /// `display` is the iMac's picture. Nil if it touches none of the others. If it touches several, the longest part counts.
    public init?(of display: CGRect, with screens: [Screen]) {
        var longest = 0.0, best: (edge: ScreenEdge, screen: Screen, part: ClosedRange<Double>)?
        for screen in screens {
            for (edge, gap) in Self.gaps(from: screen.frame, to: display) where abs(gap) <= 1 {
                let own = Self.span(of: screen.frame, edge), other = Self.span(of: display, edge)
                let from = max(own.lowerBound, other.lowerBound), to = min(own.upperBound, other.upperBound)
                guard to - from > longest else { continue }
                longest = to - from
                let length = own.upperBound - own.lowerBound
                best = (edge, screen, (from - own.lowerBound) / length ... (to - own.lowerBound) / length)
            }
        }
        guard let best else { return nil }
        (edge, screen, start, end) = (best.edge, best.screen.id, best.part.lowerBound, best.part.upperBound)
    }

    /// Where that is now. Without one, or when its screen is gone, it is the right edge of the main screen.
    public static func place(of shared: SharedEdge?, on screens: [Screen], main: CGRect)
        -> (edge: ScreenEdge, screen: CGRect, span: ClosedRange<Double>) {
        guard let shared, let screen = screens.first(where: { $0.id == shared.screen })?.frame else {
            return (.right, main, span(of: main, .right))
        }
        let whole = span(of: screen, shared.edge), length = whole.upperBound - whole.lowerBound
        return (shared.edge, screen, whole.lowerBound + shared.start * length ... whole.lowerBound + shared.end * length)
    }

    // MARK: Saving

    /// For `UserDefaults`.
    public var stored: [String: Any] { ["edge": Int(edge.rawValue), "screen": screen, "start": start, "end": end] }

    public init?(stored: Any?) {
        guard let stored = stored as? [String: Any], let screen = stored["screen"] as? String,
              let edge = (stored["edge"] as? Int).flatMap(UInt8.init(exactly:)).flatMap(ScreenEdge.init),
              let start = stored["start"] as? Double, let end = stored["end"] as? Double,
              start >= 0, start < end, end <= 1 else { return nil }
        (self.edge, self.screen, self.start, self.end) = (edge, screen, start, end)
    }

    // MARK: Geometry

    private static func gaps(from screen: CGRect, to display: CGRect) -> [(ScreenEdge, Double)] {
        [(.left, screen.minX - display.maxX), (.right, display.minX - screen.maxX),
         (.top, screen.minY - display.maxY), (.bottom, display.minY - screen.maxY)]
    }

    private static func span(of frame: CGRect, _ edge: ScreenEdge) -> ClosedRange<Double> {
        edge == .left || edge == .right ? frame.minY ... frame.maxY : frame.minX ... frame.maxX
    }
}
