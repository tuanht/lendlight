import CoreGraphics
import IOKit.graphics

/// Finds the real pixels of a screen among its modes.
public enum Panel {
    public struct Mode: Equatable, Sendable {
        public let pixelWidth, pixelHeight: Int
        public let ioFlags: UInt32

        public init(pixelWidth: Int, pixelHeight: Int, ioFlags: UInt32) {
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.ioFlags = ioFlags
        }
    }

    /// The mode with the panel's own pixels, or nil if macOS marks none. Intel iMacs mark none as
    /// native, only the default one, which is the panel's own there.
    public static func mode(in modes: [Mode]) -> Mode? {
        modes.first { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }
            ?? modes.first { $0.ioFlags & UInt32(kDisplayModeDefaultFlag) != 0 }
    }

    public static func mode(of display: CGDirectDisplayID) -> Mode? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return mode(in: modes.map { Mode(pixelWidth: $0.pixelWidth, pixelHeight: $0.pixelHeight, ioFlags: $0.ioFlags) })
    }
}
