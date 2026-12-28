import Foundation

/// Writes a line with the local time to standard output.
public func log(_ text: String) {
    let format = Date.ISO8601FormatStyle(timeZone: .current).time(includingFractionalSeconds: true)
    print("\(Date().formatted(format)) \(text)")
}
