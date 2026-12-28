import CoreGraphics

/// Where the iMac's pointer goes with the movements of the other Mac.
public struct RemotePointer: Sendable {
    /// None of them empty.
    private let screens: [CGRect]
    /// With the fraction of a point that macOS drops.
    private var place: CGPoint?

    /// `screens` in the coordinates of the pointer. Make a new one when they change.
    public init(screens: [CGRect]) {
        self.screens = screens.filter { !$0.isEmpty }
    }

    /// `actual` is where macOS says that the pointer is. Without a screen, it stays there.
    public mutating func move(dx: Double, dy: Double, actual: CGPoint) -> CGPoint {
        var start = actual
        // Further away, the iMac's own mouse has moved it.
        if let place, abs(place.x - actual.x) <= 1, abs(place.y - actual.y) <= 1 { start = place }
        let wanted = CGPoint(x: start.x + dx, y: start.y + dy)
        let next = isOnAScreen(wanted) ? wanted : stopped(wanted, from: start)
        place = next
        return next ?? actual
    }

    private func isOnAScreen(_ point: CGPoint) -> Bool {
        screens.contains { $0.contains(point) }
    }

    /// The pointer stops at the edge of the screen it is on, as with a mouse.
    private func stopped(_ wanted: CGPoint, from start: CGPoint) -> CGPoint? {
        let screen = screens.first { $0.contains(start) } ?? screens.min { distance(start, to: $0) < distance(start, to: $1) }
        return screen.map { nearest(to: wanted, on: $0) }
    }

    private func nearest(to point: CGPoint, on screen: CGRect) -> CGPoint {
        // The last whole point, because `maxX` and `maxY` are already outside.
        CGPoint(x: max(screen.minX, min(point.x, screen.maxX - 1)), y: max(screen.minY, min(point.y, screen.maxY - 1)))
    }

    private func distance(_ point: CGPoint, to screen: CGRect) -> Double {
        let near = nearest(to: point, on: screen)
        return hypot(point.x - near.x, point.y - near.y)
    }
}
