import CableCore
import Carbon.HIToolbox
import IOKit.hid
import XCTest

final class KeyMapTests: XCTestCase {
    /// By the names in Apple's `Events.h` and `IOHIDUsageTables.h`.
    private static let keyboard: [(code: Int, usage: Int)] = [
        (kVK_ANSI_A, kHIDUsage_KeyboardA), (kVK_ANSI_B, kHIDUsage_KeyboardB), (kVK_ANSI_C, kHIDUsage_KeyboardC),
        (kVK_ANSI_D, kHIDUsage_KeyboardD), (kVK_ANSI_E, kHIDUsage_KeyboardE), (kVK_ANSI_F, kHIDUsage_KeyboardF),
        (kVK_ANSI_G, kHIDUsage_KeyboardG), (kVK_ANSI_H, kHIDUsage_KeyboardH), (kVK_ANSI_I, kHIDUsage_KeyboardI),
        (kVK_ANSI_J, kHIDUsage_KeyboardJ), (kVK_ANSI_K, kHIDUsage_KeyboardK), (kVK_ANSI_L, kHIDUsage_KeyboardL),
        (kVK_ANSI_M, kHIDUsage_KeyboardM), (kVK_ANSI_N, kHIDUsage_KeyboardN), (kVK_ANSI_O, kHIDUsage_KeyboardO),
        (kVK_ANSI_P, kHIDUsage_KeyboardP), (kVK_ANSI_Q, kHIDUsage_KeyboardQ), (kVK_ANSI_R, kHIDUsage_KeyboardR),
        (kVK_ANSI_S, kHIDUsage_KeyboardS), (kVK_ANSI_T, kHIDUsage_KeyboardT), (kVK_ANSI_U, kHIDUsage_KeyboardU),
        (kVK_ANSI_V, kHIDUsage_KeyboardV), (kVK_ANSI_W, kHIDUsage_KeyboardW), (kVK_ANSI_X, kHIDUsage_KeyboardX),
        (kVK_ANSI_Y, kHIDUsage_KeyboardY), (kVK_ANSI_Z, kHIDUsage_KeyboardZ),
        (kVK_ANSI_1, kHIDUsage_Keyboard1), (kVK_ANSI_2, kHIDUsage_Keyboard2), (kVK_ANSI_3, kHIDUsage_Keyboard3),
        (kVK_ANSI_4, kHIDUsage_Keyboard4), (kVK_ANSI_5, kHIDUsage_Keyboard5), (kVK_ANSI_6, kHIDUsage_Keyboard6),
        (kVK_ANSI_7, kHIDUsage_Keyboard7), (kVK_ANSI_8, kHIDUsage_Keyboard8), (kVK_ANSI_9, kHIDUsage_Keyboard9),
        (kVK_ANSI_0, kHIDUsage_Keyboard0),
        (kVK_Return, kHIDUsage_KeyboardReturnOrEnter), (kVK_Escape, kHIDUsage_KeyboardEscape),
        (kVK_Delete, kHIDUsage_KeyboardDeleteOrBackspace), (kVK_Tab, kHIDUsage_KeyboardTab),
        (kVK_Space, kHIDUsage_KeyboardSpacebar), (kVK_ANSI_Minus, kHIDUsage_KeyboardHyphen),
        (kVK_ANSI_Equal, kHIDUsage_KeyboardEqualSign), (kVK_ANSI_LeftBracket, kHIDUsage_KeyboardOpenBracket),
        (kVK_ANSI_RightBracket, kHIDUsage_KeyboardCloseBracket), (kVK_ANSI_Backslash, kHIDUsage_KeyboardBackslash),
        (kVK_ANSI_Semicolon, kHIDUsage_KeyboardSemicolon), (kVK_ANSI_Quote, kHIDUsage_KeyboardQuote),
        (kVK_ANSI_Grave, kHIDUsage_KeyboardGraveAccentAndTilde), (kVK_ANSI_Comma, kHIDUsage_KeyboardComma),
        (kVK_ANSI_Period, kHIDUsage_KeyboardPeriod), (kVK_ANSI_Slash, kHIDUsage_KeyboardSlash),
        (kVK_ISO_Section, kHIDUsage_KeyboardNonUSBackslash), (kVK_CapsLock, kHIDUsage_KeyboardCapsLock),
        (kVK_F1, kHIDUsage_KeyboardF1), (kVK_F2, kHIDUsage_KeyboardF2), (kVK_F3, kHIDUsage_KeyboardF3),
        (kVK_F4, kHIDUsage_KeyboardF4), (kVK_F5, kHIDUsage_KeyboardF5), (kVK_F6, kHIDUsage_KeyboardF6),
        (kVK_F7, kHIDUsage_KeyboardF7), (kVK_F8, kHIDUsage_KeyboardF8), (kVK_F9, kHIDUsage_KeyboardF9),
        (kVK_F10, kHIDUsage_KeyboardF10), (kVK_F11, kHIDUsage_KeyboardF11), (kVK_F12, kHIDUsage_KeyboardF12),
        (kVK_F13, kHIDUsage_KeyboardF13), (kVK_F14, kHIDUsage_KeyboardF14), (kVK_F15, kHIDUsage_KeyboardF15),
        (kVK_F16, kHIDUsage_KeyboardF16), (kVK_F17, kHIDUsage_KeyboardF17), (kVK_F18, kHIDUsage_KeyboardF18),
        (kVK_F19, kHIDUsage_KeyboardF19), (kVK_F20, kHIDUsage_KeyboardF20),
        // `kVK_ContextualMenu`, which older SDKs don't have.
        (kVK_Help, kHIDUsage_KeyboardHelp), (0x6E, kHIDUsage_KeyboardApplication),
        (kVK_Home, kHIDUsage_KeyboardHome), (kVK_End, kHIDUsage_KeyboardEnd), (kVK_PageUp, kHIDUsage_KeyboardPageUp),
        (kVK_PageDown, kHIDUsage_KeyboardPageDown), (kVK_ForwardDelete, kHIDUsage_KeyboardDeleteForward),
        (kVK_RightArrow, kHIDUsage_KeyboardRightArrow), (kVK_LeftArrow, kHIDUsage_KeyboardLeftArrow),
        (kVK_DownArrow, kHIDUsage_KeyboardDownArrow), (kVK_UpArrow, kHIDUsage_KeyboardUpArrow),
        (kVK_ANSI_KeypadClear, kHIDUsage_KeypadNumLock), (kVK_ANSI_KeypadDivide, kHIDUsage_KeypadSlash),
        (kVK_ANSI_KeypadMultiply, kHIDUsage_KeypadAsterisk), (kVK_ANSI_KeypadMinus, kHIDUsage_KeypadHyphen),
        (kVK_ANSI_KeypadPlus, kHIDUsage_KeypadPlus), (kVK_ANSI_KeypadEnter, kHIDUsage_KeypadEnter),
        (kVK_ANSI_KeypadDecimal, kHIDUsage_KeypadPeriod), (kVK_ANSI_KeypadEquals, kHIDUsage_KeypadEqualSign),
        (kVK_ANSI_Keypad0, kHIDUsage_Keypad0), (kVK_ANSI_Keypad1, kHIDUsage_Keypad1), (kVK_ANSI_Keypad2, kHIDUsage_Keypad2),
        (kVK_ANSI_Keypad3, kHIDUsage_Keypad3), (kVK_ANSI_Keypad4, kHIDUsage_Keypad4), (kVK_ANSI_Keypad5, kHIDUsage_Keypad5),
        (kVK_ANSI_Keypad6, kHIDUsage_Keypad6), (kVK_ANSI_Keypad7, kHIDUsage_Keypad7), (kVK_ANSI_Keypad8, kHIDUsage_Keypad8),
        (kVK_ANSI_Keypad9, kHIDUsage_Keypad9),
        (kVK_JIS_KeypadComma, kHIDUsage_KeypadComma), (kVK_JIS_Underscore, kHIDUsage_KeyboardInternational1),
        (kVK_JIS_Yen, kHIDUsage_KeyboardInternational3), (kVK_JIS_Kana, kHIDUsage_KeyboardLANG1),
        (kVK_JIS_Eisu, kHIDUsage_KeyboardLANG2),
        (kVK_Control, kHIDUsage_KeyboardLeftControl), (kVK_Shift, kHIDUsage_KeyboardLeftShift),
        (kVK_Option, kHIDUsage_KeyboardLeftAlt), (kVK_Command, kHIDUsage_KeyboardLeftGUI),
        (kVK_RightControl, kHIDUsage_KeyboardRightControl), (kVK_RightShift, kHIDUsage_KeyboardRightShift),
        (kVK_RightOption, kHIDUsage_KeyboardRightAlt), (kVK_RightCommand, kHIDUsage_KeyboardRightGUI),
    ]
    private static let consumer: [(code: Int, usage: Int)] = [
        (kVK_VolumeUp, kHIDUsage_Csmr_VolumeIncrement), (kVK_VolumeDown, kHIDUsage_Csmr_VolumeDecrement),
        (kVK_Mute, kHIDUsage_Csmr_Mute), (kVK_Function, kHIDUsage_Csmr_ACKeyboardLayoutSelect),
    ]

    func testKeyMapGoesBothWays() {
        XCTAssertEqual(KeyMap.usage(forKeyCode: 0), 0x070004)
        let expected = Self.keyboard.map { ($0.code, kHIDPage_KeyboardOrKeypad << 16 | $0.usage) }
            + Self.consumer.map { ($0.code, kHIDPage_Consumer << 16 | $0.usage) }
        for (code, usage) in expected {
            XCTAssertEqual(KeyMap.usage(forKeyCode: UInt16(code)), UInt32(usage), "key code \(code)")
            XCTAssertEqual(KeyMap.keyCode(forUsage: UInt32(usage)), UInt16(code), "usage \(usage)")
        }
        let known = (0 ... UInt16.max).filter { KeyMap.usage(forKeyCode: $0) != nil }
        XCTAssertEqual(known.map(Int.init), expected.map(\.0).sorted(), "every key code, and no other")
    }

    func testUnknownKeys() {
        for code in [0x34, 0x7F, 0xFFFF] as [UInt16] { XCTAssertNil(KeyMap.usage(forKeyCode: code)) }
        for usage in [0, 4, 0x070000, 0x070032, 0x0C0004, .max] as [UInt32] { XCTAssertNil(KeyMap.keyCode(forUsage: usage)) }
    }
}
