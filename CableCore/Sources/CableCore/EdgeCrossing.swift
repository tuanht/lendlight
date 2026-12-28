import CoreGraphics

/// Notices when the pointer is pushed through the edge of a screen, towards the other Mac.
public struct EdgeCrossing: Sendable {
    private let edge: ScreenEdge
    private let screen: CGRect
    private let span: ClosedRange<Double>

    /// How far the pointer would have gone beyond the edge.
    private var pushed = 0.0
    private var last: CGPoint?

    /// `span` is the part of the edge that the other screen touches: from top to bottom for `left` and `right`, from left to
    /// right for `top` and `bottom`, in the coordinates of `screen`. With an empty one, nothing ever crosses.
    public init(edge: ScreenEdge, screen: CGRect, span: ClosedRange<Double>) {
        self.edge = edge
        self.screen = screen
        self.span = span
    }

    /// `location` is where the pointer is after the movement, with y downwards.
    ///
    /// Returns the place where it crosses, measured along `span`: 0 is its top or left end and 1 its bottom or right end.
    /// So 0 to 1 is the whole edge of the other screen, also when `span` is only a part of this one.
    public mutating func moved(dx: Double, dy: Double, at location: CGPoint, buttonHeld: Bool) -> Double? {
        let outward = switch edge {
        case .left: -dx
        case .right: dx
        case .top: -dy
        case .bottom: dy
        }
        // The way to the edge is no push.
        let travelled = last.map { max(0, depth(of: $0) - depth(of: location)) } ?? 0
        last = location

        let along = edge == .left || edge == .right ? location.y : location.x
        // macOS stops the pointer up to 1 point before the edge.
        guard !buttonHeld, outward >= 0, (0 ... 1).contains(depth(of: location)),
              span.contains(along), span.lowerBound < span.upperBound else {
            pushed = 0
            return nil
        }
        pushed += max(0, outward - travelled)
        guard pushed >= InputDefaults.push else { return nil }
        pushed = 0
        return (along - span.lowerBound) / (span.upperBound - span.lowerBound)
    }

    /// How far inside the screen a point is, seen from the edge.
    private func depth(of point: CGPoint) -> Double {
        switch edge {
        case .left: point.x - screen.minX
        case .right: screen.maxX - point.x
        case .top: point.y - screen.minY
        case .bottom: screen.maxY - point.y
        }
    }
}
