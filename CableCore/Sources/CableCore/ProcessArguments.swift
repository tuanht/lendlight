import Darwin
import Foundation

/// The arguments that another process of the same user was started with.
public enum ProcessArguments {
    /// The first one is the name of the program. Nil if macOS doesn't tell.
    public static func of(_ pid: pid_t) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return nil }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ sysctl(&name, 3, $0.baseAddress, &size, nil, 0) }) == 0 else { return nil }
        return parse(data.prefix(size))
    }

    /// The number of arguments, the path of the program, padding, the arguments, and then the environment.
    /// All texts end with a zero.
    public static func parse(_ data: Data) -> [String]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard count >= 0 else { return nil }
        let afterPath = bytes.dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        let texts = afterPath.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
        // The last piece is what follows the arguments.
        guard texts.count == count + 1 else { return nil }
        return texts.dropLast().map { String(decoding: $0, as: UTF8.self) }
    }
}
