import CableCore
import XCTest

final class BrightnessKeyPressTests: XCTestCase {
    func testSystemDefinedEvents() {
        XCTAssertEqual(BrightnessKeyPress(subtype: 8, data1: 0x0002_0A00), .init(key: .up, isDown: true, isRepeat: false))
        XCTAssertEqual(BrightnessKeyPress(subtype: 8, data1: 0x0002_0A01), .init(key: .up, isDown: true, isRepeat: true))
        XCTAssertEqual(BrightnessKeyPress(subtype: 8, data1: 0x0002_0B00), .init(key: .up, isDown: false, isRepeat: false))
        XCTAssertEqual(BrightnessKeyPress(subtype: 8, data1: 0x0003_0A00), .init(key: .down, isDown: true, isRepeat: false))
        XCTAssertEqual(BrightnessKeyPress(subtype: 8, data1: 0x0003_0B00), .init(key: .down, isDown: false, isRepeat: false))
    }

    func testOtherSystemDefinedEvents() {
        // Volume up, another subtype, and states that are neither down nor up.
        XCTAssertNil(BrightnessKeyPress(subtype: 8, data1: 0x0000_0A00))
        XCTAssertNil(BrightnessKeyPress(subtype: 7, data1: 0x0002_0A00))
        XCTAssertNil(BrightnessKeyPress(subtype: 8, data1: 0x0002_0000))
        XCTAssertNil(BrightnessKeyPress(subtype: 8, data1: -1))
    }

    func testOrdinaryKeyCodes() {
        XCTAssertEqual(BrightnessKeyPress(keyCode: 144, isDown: true, isRepeat: true), .init(key: .up, isDown: true, isRepeat: true))
        XCTAssertEqual(BrightnessKeyPress(keyCode: 145, isDown: false, isRepeat: false), .init(key: .down, isDown: false, isRepeat: false))
        XCTAssertNil(BrightnessKeyPress(keyCode: 0, isDown: true, isRepeat: false))
    }

    func testModifiers() {
        typealias Modifiers = BrightnessKeyRouter.Modifiers
        XCTAssertEqual(Modifiers(shift: false, option: false, controlOrCommand: false), .none)
        XCTAssertEqual(Modifiers(shift: true, option: true, controlOrCommand: false), .shiftOption)
        XCTAssertEqual(Modifiers(shift: false, option: true, controlOrCommand: false), .other)
        XCTAssertEqual(Modifiers(shift: true, option: true, controlOrCommand: true), .other)
        XCTAssertEqual(Modifiers(shift: false, option: false, controlOrCommand: true), .other)
        // macOS changes the brightness with Shift alone as without it.
        XCTAssertEqual(Modifiers(shift: true, option: false, controlOrCommand: false), .none)
    }
}
