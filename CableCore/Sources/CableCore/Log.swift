import Foundation
import os

private let system = Logger(subsystem: "dev.lendlight", category: "speed")

/// Writes a line with the local time to standard output.
public func log(_ text: String) {
    let format = Date.ISO8601FormatStyle(timeZone: .current).time(includingFractionalSeconds: true)
    print("\(Date().formatted(format)) \(text)")
}

/// Also writes the line into the log of macOS, where it is still found later, in a release too. Anyone who gets that log can
/// read it, so give it no names, addresses or keys.
public func logToSystem(_ text: String) {
    log(text)
    system.notice("\(text, privacy: .public)")
}
