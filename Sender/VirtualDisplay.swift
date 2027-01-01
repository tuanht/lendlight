import AppKit
import CableCore
import CoreGraphics
import Foundation
import os

/// The iMac as a screen of this Mac. The screen lasts as long as this object.
///
/// Never create it, select a size or call `extend` on the main thread. All of them wait for macOS,
/// up to a few seconds, and Core Graphics learns of the change only if the main run loop is
/// running meanwhile. A run loop nested in the waiting code is not enough: it misses changes that
/// came while the main thread was busy.
final class VirtualDisplay {
    private static let log = Logger(subsystem: "dev.lendlight.sender", category: "VirtualDisplay")

    private static let vendorID: UInt32 = 0x3194, productID: UInt32 = 0x0500

    private let screen: CGVirtualDisplay
    private let sizes: [DisplaySize]
    private let mirrorGuard: MirrorGuard

    var displayID: CGDirectDisplayID { screen.displayID }

    /// Whether this Mac has a screen that isn't a virtual display of Lendlight.
    static var hasOtherScreen: Bool { onlineDisplays().contains { !isOwn($0) } }

    /// What macOS says about the displays now, to compare it with its reports.
    static var sleepState: SleepCheck.Displays {
        let displays = onlineDisplays().map { (isOwn: isOwn($0), isAsleep: CGDisplayIsAsleep($0) != 0) }
        return SleepCheck.Displays(real: displays.filter { !$0.isOwn }.map(\.isAsleep),
                                   own: displays.filter(\.isOwn).map(\.isAsleep))
    }

    /// The virtual display that exists now.
    static var presentID: CGDirectDisplayID? { onlineDisplays().first(where: isOwn) }

    /// Its size.
    static var presentSize: DisplaySize? {
        presentID.flatMap(CGDisplayCopyDisplayMode)
            .map { DisplaySize(width: $0.width, height: $0.height) }
    }

    static let sharedEdgeKey = "sharedEdge"

    /// Where the virtual display touches another screen now.
    static var sharedEdge: SharedEdge? {
        presentID.flatMap { SharedEdge(of: CGDisplayBounds($0), with: otherScreens) }
    }

    /// Where it touched one when it was removed last, on the screens that are there now.
    static func sharedPlace(in settings: UserDefaults) -> InputCapture.Edge {
        let saved = SharedEdge(stored: settings.object(forKey: sharedEdgeKey))
        let place = SharedEdge.place(of: saved, on: otherScreens, main: CGDisplayBounds(CGMainDisplayID()))
        return InputCapture.Edge(edge: place.edge, screen: place.screen, span: place.span)
    }

    /// A screen that isn't the iMac's, which may be about to go. The one with the pointer, if possible.
    @MainActor
    static var screenForPanel: NSScreen? {
        let own = presentID, number = NSDeviceDescriptionKey("NSScreenNumber"), pointer = NSEvent.mouseLocation
        let screens = NSScreen.screens.filter { $0.deviceDescription[number] as? CGDirectDisplayID != own }
        return screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? screens.first
    }

    private static var otherScreens: [SharedEdge.Screen] {
        onlineDisplays().filter { !isOwn($0) }.compactMap { display in
            guard let id = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
            return .init(id: CFUUIDCreateString(nil, id) as String, frame: CGDisplayBounds(display))
        }
    }

    /// What macOS says about this screen's size, and about all screens.
    var look: DisplaySizeWatch.Look {
        let size = CGDisplayCopyDisplayMode(displayID).map(ShownSize.init)
        return .init(size: size, screens: Dictionary(onlineDisplays().map { ($0, CGDisplayMirrorsDisplay($0)) }) { first, _ in first })
    }

    private static func isOwn(_ display: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(display) == vendorID && CGDisplayModelNumber(display) == productID
    }

    /// The sizes macOS lists as Retina sizes for the desktop, the smallest first.
    var offered: [DisplaySize] { sizes.filter { Self.retinaMode($0, of: displayID) != nil } }

    /// macOS remembers the screen's place and size by `serial`, so give each iMac its own. It may still start the screen in
    /// any size, also in one without Retina, so call `select` afterwards.
    init?(name: String, serial: UInt32) {
        var sizes = DisplaySizes.all
        var screen = Self.create(name: name, serial: serial, sizes: sizes)
        if screen.map({ !Self.offersLargest(of: sizes, on: $0.displayID) }) ?? true {
            if let refused = screen?.displayID {
                screen = nil
                // Two screens with one identity, or a reused unit number, would confuse macOS.
                guard waitForDisplays(upTo: 10, until: { !isOnline(refused) }) else { return nil }
            }
            sizes[sizes.count - 1] = DisplaySizes.smallerLargest
            screen = Self.create(name: name, serial: serial, sizes: sizes)
        }
        guard let screen,
              waitForDisplays(upTo: 3, until: {
                  isOnline(screen.displayID) && Self.retinaMode(DisplaySizes.standard, of: screen.displayID) != nil
              })
        else {
            Self.log.error("macOS did not create the virtual display")
            return nil
        }
        self.screen = screen
        self.sizes = sizes
        mirrorGuard = MirrorGuard(displayID: screen.displayID)
        mirrorGuard.start()

        _ = extend()
    }

    deinit {
        mirrorGuard.stop()
    }

    /// Returns whether the screen now has this size. macOS saves it too, even if the screen
    /// already had it.
    func select(_ size: DisplaySize) -> Bool {
        dispatchPrecondition(condition: .notOnQueue(.main))
        return mirrorGuard.queue.sync { change(to: size) }
    }

    /// Ends any mirroring with this screen. Returns true when it isn't mirrored afterwards.
    /// The screen also does this by itself whenever macOS mirrors it.
    func extend() -> Bool {
        dispatchPrecondition(condition: .notOnQueue(.main))
        return mirrorGuard.queue.sync { mirrorGuard.detach() }
    }

    private func change(to size: DisplaySize) -> Bool {
        guard let mode = Self.retinaMode(size, of: displayID) else { return false }
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(configuration, displayID, mode, nil) == .success else {
            CGCancelDisplayConfiguration(configuration)
            return false
        }
        guard CGCompleteDisplayConfiguration(configuration, .permanently) == .success else { return false }
        return waitForDisplays(upTo: 2) { shows(mode) }
    }

    private func shows(_ mode: CGDisplayMode) -> Bool {
        guard let current = CGDisplayCopyDisplayMode(displayID) else { return false }
        return current.width == mode.width && current.height == mode.height
            && current.pixelWidth == mode.pixelWidth && current.pixelHeight == mode.pixelHeight
    }

    private static func create(name: String, serial: UInt32, sizes: [DisplaySize]) -> CGVirtualDisplay? {
        // The pool keeps no reference behind, which would keep the screen after its release.
        autoreleasepool {
            let largest = sizes[sizes.count - 1]
            let descriptor = CGVirtualDisplayDescriptor()
            descriptor.setDispatchQueue(.main)
            descriptor.name = name
            descriptor.vendorID = vendorID
            descriptor.productID = productID
            descriptor.serialNum = serial
            // The iMac's real panel. macOS seems to pick its default size from it.
            descriptor.sizeInMillimeters = CGSize(width: 597, height: 336)
            // macOS refuses the whole list of sizes if one is larger than this.
            descriptor.maxPixelsWide = UInt32(largest.pixelWidth)
            descriptor.maxPixelsHigh = UInt32(largest.pixelHeight)
            let colorSetters = [
                #selector(setter: CGVirtualDisplayDescriptor.redPrimary),
                #selector(setter: CGVirtualDisplayDescriptor.greenPrimary),
                #selector(setter: CGVirtualDisplayDescriptor.bluePrimary),
                #selector(setter: CGVirtualDisplayDescriptor.whitePoint),
            ]
            if colorSetters.allSatisfy(descriptor.responds(to:)) {
                // Display P3
                descriptor.redPrimary = CGPoint(x: 0.680, y: 0.320)
                descriptor.greenPrimary = CGPoint(x: 0.265, y: 0.690)
                descriptor.bluePrimary = CGPoint(x: 0.150, y: 0.060)
                descriptor.whitePoint = CGPoint(x: 0.3127, y: 0.3290)
            }

            let settings = CGVirtualDisplaySettings()
            settings.hiDPI = 1
            settings.modes = sizes.reversed().map {
                CGVirtualDisplayMode(width: UInt32($0.width), height: UInt32($0.height), refreshRate: 60)
            }
            guard let screen = CGVirtualDisplay(descriptor: descriptor), screen.apply(settings) else { return nil }
            return screen
        }
    }

    private static func offersLargest(of sizes: [DisplaySize], on display: CGDirectDisplayID) -> Bool {
        waitForDisplays(upTo: 3) { retinaMode(sizes[sizes.count - 1], of: display) != nil }
    }

    private static func retinaMode(_ size: DisplaySize, of display: CGDirectDisplayID) -> CGDisplayMode? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return modes.first {
            $0.width == size.width && $0.height == size.height
                && $0.pixelWidth == size.pixelWidth && $0.pixelHeight == size.pixelHeight
                && $0.isUsableForDesktopGUI()
        }
    }
}

func onlineDisplays() -> [CGDirectDisplayID] {
    var count: UInt32 = 0
    CGGetOnlineDisplayList(0, nil, &count)
    var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetOnlineDisplayList(count, &displays, &count)
    return Array(displays.prefix(Int(count)))
}

func isOnline(_ display: CGDirectDisplayID) -> Bool {
    onlineDisplays().contains(display)
}

/// Waits for a display change. See `VirtualDisplay` for why this must not be the main thread.
func waitForDisplays(upTo seconds: Double, until condition: () -> Bool) -> Bool {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        usleep(20_000)
    }
    return true
}
