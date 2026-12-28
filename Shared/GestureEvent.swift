// The fields of a pinch, and how private functions are looked up, are as in GlassPad's Sources/TrackpadEngine.swift
// (commit 49536238a2dcb0334d0dfc8c3a8bbfbad4d5136e, MIT License, Copyright (c) 2026 Tsang (ok123zxx)). Written anew for Lendlight.
import CableCore
import CoreGraphics
import Foundation

/// Reads the trackpad's gestures from the events of macOS, and makes such events. `GestureFields` says what is in them and where
/// that is known from. Making one posts nothing.
enum GestureEvent {
    /// What this Mac's trackpad does. Nil when it can't be read, as with most events of the types 29 and 30.
    static func read(_ event: CGEvent) -> GestureStep? {
        var fields = Self.fields(of: event)
        // macOS 27 may leave the fields of a swipe empty and attach another event. Asking for that costs more.
        if fields.type == GestureFields.dockSwipe, fields.kind == 0 { fields.attached = Attached.read(from: event) }
        return fields.step(GestureSigns(macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                        isScrollingNatural: isScrollingNatural))
    }

    /// For the iMac, whose macOS is older than 26. The one who posts it gives it its place and flags.
    static func make(_ step: GestureStep) -> [CGEvent]? {
        guard let fields = GestureFields(step), let type = CGEventType(rawValue: fields.type),
              let event = CGEvent(source: nil) else { return nil }
        event.type = type
        set(110, fields.kind, in: event)
        set(132, fields.phase, in: event)
        if fields.type == GestureFields.gesture {
            // GlassPad fills all of these. On macOS 27 they are one, and an older version may read any of them.
            for field in [113, 114, 116, 118] as [UInt32] { set(field, fields.value, in: event) }
            set(101, Int64(4), in: event)
        } else {
            set(123, fields.motion, in: event)
            set(124, fields.progress, in: event)
            set(129, fields.velocityX, in: event)
            set(130, fields.velocityY, in: event)
        }
        return [event]
    }

    /// Takes the movement out of a swipe that is over, so that the Dock only hears that it is. InstantSpaceSwitcher does the same on
    /// macOS 27. An attached event stays as it was.
    static func removeMovement(from event: CGEvent) {
        for field in [124, 129, 130] as [UInt32] { set(field, 0.0, in: event) }
    }

    /// For the log of a test. It holds no more than the finger's movement.
    static func text(_ event: CGEvent) -> String {
        let fields = Self.fields(of: event)
        var text = "type \(fields.type), 110 = \(fields.kind), 132 = \(fields.phase), 123 = \(fields.motion), "
            + String(format: "113 = %.4f, 124 = %.4f, 129 = %.3f, 130 = %.3f",
                     fields.value, fields.progress, fields.velocityX, fields.velocityY)
        if let attached = Attached.read(from: event) {
            text += "; attached: type \(attached.type), phase \(attached.phase), motion \(attached.motion), "
                + String(format: "progress %.4f, velocity %.3f %.3f", attached.progress, attached.velocityX, attached.velocityY)
        }
        return text
    }

    static func kind(of event: CGEvent) -> Int64 { fields(of: event).kind }

    private static func fields(of event: CGEvent) -> GestureFields {
        func whole(_ field: UInt32) -> Int64 { CGEventField(rawValue: field).map(event.getIntegerValueField) ?? 0 }
        func double(_ field: UInt32) -> Double { CGEventField(rawValue: field).map(event.getDoubleValueField) ?? 0 }
        return GestureFields(type: event.type.rawValue, kind: whole(110), phase: whole(132), motion: whole(123), value: double(113),
                             progress: double(124), velocityX: double(129), velocityY: double(130))
    }

    private static func set(_ field: UInt32, _ value: Int64, in event: CGEvent) {
        CGEventField(rawValue: field).map { event.setIntegerValueField($0, value: value) }
    }

    private static func set(_ field: UInt32, _ value: Double, in event: CGEvent) {
        CGEventField(rawValue: field).map { event.setDoubleValueField($0, value: value) }
    }

    /// It is on unless the user turned it off.
    private static var isScrollingNatural: Bool {
        UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    /// Private functions of macOS, looked up while the app runs. Without one of them, nothing counts as attached.
    private enum Attached {
        private typealias Copy = @convention(c) (CGEvent) -> UnsafeMutableRawPointer?
        private typealias GetType = @convention(c) (UnsafeMutableRawPointer) -> UInt32
        private typealias GetPhase = @convention(c) (UnsafeMutableRawPointer) -> UInt16
        private typealias GetInteger = @convention(c) (UnsafeMutableRawPointer, UInt32) -> CFIndex
        private typealias GetDouble = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double

        private static let copy = find("SLEventCopyIOHIDEvent", as: Copy.self)
        private static let getType = find("IOHIDEventGetType", as: GetType.self)
        private static let getPhase = find("IOHIDEventGetPhase", as: GetPhase.self)
        private static let getInteger = find("IOHIDEventGetIntegerValue", as: GetInteger.self)
        private static let getDouble = find("IOHIDEventGetDoubleValue", as: GetDouble.self)

        /// A field is the type of the event in the upper 16 bits, and its number in the lower ones.
        private static let swipe: UInt32 = 23 << 16, velocity: UInt32 = 9 << 16

        static func read(from event: CGEvent) -> GestureFields.Attached? {
            guard let copy, let getType, let getPhase, let getInteger, let getDouble, let attached = copy(event) else { return nil }
            defer { Unmanaged<AnyObject>.fromOpaque(attached).release() }
            return .init(type: Int64(getType(attached)), phase: Int64(getPhase(attached)),
                         motion: Int64(getInteger(attached, swipe | 1)), progress: getDouble(attached, swipe | 2),
                         velocityX: getDouble(attached, velocity), velocityY: getDouble(attached, velocity | 1))
        }

        private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
            // In every library that the app has loaded.
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
        }
    }
}
