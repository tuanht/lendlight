// Prints the properties and methods, with their types, of the private Core Graphics classes for a
// virtual display, as the Objective-C runtime of this Mac knows them. It creates no display.
// Sender/VirtualDisplayAPI.h is written from this output.
//
// Run: swift scripts/print-virtual-display-api.swift

import CoreGraphics
import Foundation
import ObjectiveC

func printMethods(of type: AnyClass, sign: String) {
    var count: UInt32 = 0
    guard let methods = class_copyMethodList(type, &count) else { return }
    defer { free(methods) }
    for method in UnsafeBufferPointer(start: methods, count: Int(count)) {
        let types = method_getTypeEncoding(method).map { String(cString: $0) } ?? "?"
        print("  \(sign) \(NSStringFromSelector(method_getName(method)))  \(types)")
    }
}

func printProperties(of type: AnyClass) {
    var count: UInt32 = 0
    guard let properties = class_copyPropertyList(type, &count) else { return }
    defer { free(properties) }
    for property in UnsafeBufferPointer(start: properties, count: Int(count)) {
        let attributes = property_getAttributes(property).map { String(cString: $0) } ?? "?"
        print("  @property \(String(cString: property_getName(property)))  \(attributes)")
    }
}

print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
for name in ["CGVirtualDisplay", "CGVirtualDisplayDescriptor", "CGVirtualDisplayMode", "CGVirtualDisplaySettings"] {
    guard let type = NSClassFromString(name) else {
        print("\n\(name): this macOS doesn't have it")
        continue
    }
    print("\n\(name)")
    printProperties(of: type)
    printMethods(of: type, sign: "-")
    if let meta = object_getClass(type) { printMethods(of: meta, sign: "+") }
}
