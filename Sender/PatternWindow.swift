import AppKit
import CableCore

/// Covers the virtual display with single-pixel lines, to see any scaling on the iMac.
@MainActor
final class PatternWindow {
    private let window: NSWindow

    /// Fails when AppKit doesn't know the display yet, or not yet in this size.
    init?(on display: CGDirectDisplayID, in size: ShownSize) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { $0.deviceDescription[key] as? CGDirectDisplayID == display }),
              screen.frame.size == CGSize(width: size.points.width, height: size.points.height),
              let image = Self.image(width: size.pixels.width, height: size.pixels.height)
        else { return nil }
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.animationBehavior = .none
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let layer = CALayer()
        layer.contents = image
        layer.contentsScale = CGFloat(size.pixels.width) / CGFloat(size.points.width)
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.layer = layer
        view.wantsLayer = true
        window.contentView = view
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
    }

    func close() {
        window.close()
    }

    private static func image(width: Int, height: Int) -> CGImage? {
        let pixels = LinePattern.bgra(width: width, height: height)
        guard let data = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData),
              let colors = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
        let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: colors, bitmapInfo: CGBitmapInfo(rawValue: layout), provider: data, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}
