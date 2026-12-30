import CoreGraphics
import Foundation
import os

/// The brightness of this Mac's built-in screen, through private functions of macOS that are looked up while the app runs.
/// If a macOS update removes one, its part here returns nil or false, and the app runs without it.
/// The declarations were compared with those in Lunar and MonitorControl.
enum PanelBrightness {
    /// Nil on a Mac without one, and while a MacBook's lid is closed.
    static func builtInDisplay() -> CGDirectDisplayID? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// Whether this version of macOS still has the function.
    static var canReadLevel: Bool { Functions.getLevel != nil }

    /// The position of macOS's own brightness slider, from 0 to 1.
    static func level(_ id: CGDirectDisplayID) -> Double? {
        var level: Float = -1
        guard let get = Functions.getLevel, get(id, &level) == 0 else { return nil }
        return valid(Double(level))
    }

    static func setLevel(_ level: Double, _ id: CGDirectDisplayID) -> Bool {
        guard let level = valid(level), let canChange = Functions.canChangeLevel, canChange(id),
              let set = Functions.setLevel else { return false }
        return set(id, Float(level)) == 0
    }

    /// Whether macOS adapts the level to the light in the room. Nil without a light sensor.
    static func isAutomatic(_ id: CGDirectDisplayID) -> Bool? {
        var isOn = false
        guard let hasSensor = Functions.hasAutomatic, hasSensor(id),
              let get = Functions.getAutomatic, get(id, &isOn) == 0 else { return nil }
        return isOn
    }

    static func setAutomatic(_ on: Bool, _ id: CGDirectDisplayID) -> Bool {
        guard let hasSensor = Functions.hasAutomatic, hasSensor(id), let set = Functions.setAutomatic else { return false }
        return set(id, on) == 0
    }

    /// How much light the screen gives at evenly spaced levels, in nits. Nil on a Mac whose macOS doesn't say so.
    static func nits() -> [Double]? {
        let get = NSSelectorFromString("copyPropertyForKey:")
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let client = (NSClassFromString("BrightnessSystemClient") as? NSObject.Type)?.init(), client.responds(to: get),
              let status = client.perform(get, with: "StatusInfo")?.takeRetainedValue() as? [String: Any],
              let displays = status["CBDisplays"] as? [String: [String: Any]] else { return nil }
        let builtIn = displays.values.first { ($0["Display"] as? [String: Any])?["DisplayServicesIsBuiltInDisplay"] as? Bool == true }
        return (builtIn?["BrightnessControlCapabilities"] as? [String: Any])?["NitsToUserBrightnessTable"] as? [Double]
    }

    // MARK: Changes

    private static let observers = OSAllocatedUnfairLock<[CGDirectDisplayID: @Sendable (Double) -> Void]>(initialState: [:])

    /// Calls `changed` on the main thread with each new level that macOS reports. It replaces an earlier observer.
    static func observe(_ id: CGDirectDisplayID, _ changed: @escaping @Sendable (Double) -> Void) -> Bool {
        guard let register = Functions.register else { return false }
        let isRegistered = observers.withLock { $0.updateValue(changed, forKey: id) != nil }
        if isRegistered || register(id, id, levelChanged) == 0 { return true }
        observers.withLock { $0[id] = nil }
        return false
    }

    static func stopObserving(_ id: CGDirectDisplayID) {
        guard observers.withLock({ $0.removeValue(forKey: id) }) != nil else { return }
        _ = Functions.unregister?(id, id)
    }

    /// macOS hands back the number given at registration where other callbacks have a pointer.
    private static let levelChanged: CFNotificationCallback = { _, observer, _, _, userInfo in
        let id = CGDirectDisplayID(truncatingIfNeeded: UInt(bitPattern: observer))
        guard let value = (userInfo as NSDictionary?)?["value"] as? Double, let level = valid(value) else { return }
        DispatchQueue.main.async { observers.withLock { $0[id] }?(level) }
    }

    private static func valid(_ level: Double) -> Double? {
        // NaN isn't in the range either.
        (0 ... 1).contains(level) ? level : nil
    }

    // MARK: The private functions

    /// All that return a number return 0 on success.
    private enum Functions {
        typealias Ask = @convention(c) (CGDirectDisplayID) -> Bool

        static let getLevel = find("GetBrightness", as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
        static let setLevel = find("SetBrightness", as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
        static let canChangeLevel = find("CanChangeBrightness", as: Ask.self)
        static let hasAutomatic = find("HasAmbientLightCompensation", as: Ask.self)
        static let getAutomatic = find("AmbientLightCompensationEnabled",
                                       as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32).self)
        static let setAutomatic = find("EnableAmbientLightCompensation", as: (@convention(c) (CGDirectDisplayID, Bool) -> Int32).self)
        static let register = find("RegisterForBrightnessChangeNotifications",
                                   as: (@convention(c) (CGDirectDisplayID, CGDirectDisplayID, CFNotificationCallback) -> Int32).self)
        static let unregister = find("UnregisterForBrightnessChangeNotifications",
                                     as: (@convention(c) (CGDirectDisplayID, CGDirectDisplayID) -> Int32).self)

        private static let framework = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

        private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
            framework.flatMap { dlsym($0, "DisplayServices" + name) }.map { unsafeBitCast($0, to: type) }
        }
    }
}
