/// A brightness key going down or up, read from an event of macOS.
public struct BrightnessKeyPress: Equatable, Sendable {
    public let key: BrightnessKeyRouter.Key
    public let isDown, isRepeat: Bool

    public init(key: BrightnessKeyRouter.Key, isDown: Bool, isRepeat: Bool) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
    }

    /// From a system-defined event. `data1` holds the key in its upper half, then its state, then whether it repeats.
    /// Nil for anything else than a brightness key.
    public init?(subtype: Int, data1: Int) {
        // The names in IOKit's ev_keymap.h: NX_SUBTYPE_AUX_CONTROL_BUTTONS, NX_KEYTYPE_BRIGHTNESS_UP and _DOWN.
        guard subtype == 8, let key = Self.key(Self.code(data1: data1), up: 2, down: 3) else { return nil }
        switch (data1 >> 8) & 0xFF {
        case 0x0A: self.init(key: key, isDown: true, isRepeat: data1 & 1 == 1)
        case 0x0B: self.init(key: key, isDown: false, isRepeat: false)
        default: return nil
        }
    }

    /// From an ordinary key event, which some keyboards send instead.
    public init?(keyCode: Int, isDown: Bool, isRepeat: Bool) {
        guard let key = Self.key(keyCode, up: 144, down: 145) else { return nil }
        self.init(key: key, isDown: isDown, isRepeat: isRepeat)
    }

    /// The key's code in a system-defined event.
    public static func code(data1: Int) -> Int { (data1 >> 16) & 0xFFFF }

    private static func key(_ code: Int, up: Int, down: Int) -> BrightnessKeyRouter.Key? {
        code == up ? .up : code == down ? .down : nil
    }
}

extension BrightnessKeyRouter.Modifiers {
    public init(shift: Bool, option: Bool, controlOrCommand: Bool) {
        // Shift alone changes nothing for macOS.
        self = controlOrCommand || (option && !shift) ? .other : option ? .shiftOption : .none
    }
}
