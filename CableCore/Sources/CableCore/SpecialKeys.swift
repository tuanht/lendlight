/// The keys that change what others do. macOS reports them with flags instead of a press and a release.
public enum ModifierKeys {
    static let capsLock: UInt32 = 0x070039
    private static let globe: UInt32 = 0x0C029D

    /// By usage code: the flag for both keys of a pair, and the one for this key alone, from `CGEventFlags` and IOKit's
    /// IOLLEvent.h.
    private static let flags: [UInt32: (both: UInt64, own: UInt64)] = [
        0x0700E0: (0x040000, 0x0001), 0x0700E4: (0x040000, 0x2000),
        0x0700E1: (0x020000, 0x0002), 0x0700E5: (0x020000, 0x0004),
        0x0700E2: (0x080000, 0x0020), 0x0700E6: (0x080000, 0x0040),
        0x0700E3: (0x100000, 0x0008), 0x0700E7: (0x100000, 0x0010),
        capsLock: (0x010000, 0), globe: (0x800000, 0),
    ]

    public static func contains(_ usage: UInt32) -> Bool { flags[usage] != nil }

    /// The flags of an event while these keys are down.
    public static func flags(for held: Set<UInt32>) -> UInt64 {
        held.reduce(0) { result, usage in flags[usage].map { result | $0.both | $0.own } ?? result }
    }

    /// Whether this key is down after an event with these flags. False for another key.
    public static func isDown(_ usage: UInt32, in given: UInt64) -> Bool {
        guard let (both, own) = flags[usage], given & both != 0 else { return false }
        // Some programs post events that don't say which one of a pair it is.
        let ofPair = flags.values.reduce(0) { $1.both == both ? $0 | $1.own : $0 }
        return given & ofPair == 0 || given & own != 0
    }
}

/// The keys for volume and media, which macOS reports as events of its own.
public enum MediaKeys {
    /// The codes from IOKit's ev_keymap.h, and the USB usages of the consumer page.
    private static let table: [(code: Int, usage: UInt32)] = [
        // Volume up and down, mute
        (0, 0x0C00E9), (1, 0x0C00EA), (7, 0x0C00E2),
        // Play, next, previous, fast forward, rewind
        (16, 0x0C00CD), (17, 0x0C00B5), (18, 0x0C00B6), (19, 0x0C00B3), (20, 0x0C00B4),
    ]

    public static func usage(forCode code: Int) -> UInt32? { table.first { $0.code == code }?.usage }
    public static func code(forUsage usage: UInt32) -> Int? { table.first { $0.usage == usage }?.code }
}
