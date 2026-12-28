import CableCore
import CoreGraphics
import XCTest

/// Makes events of macOS, but posts none.
final class MacEventTests: XCTestCase {
    private let source = CGEventSource(stateID: .privateState)

    private func key(_ code: UInt16, _ isDown: Bool, _ flags: UInt64 = 0) -> CGEvent {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)!
        event.flags = CGEventFlags(rawValue: flags)
        return event
    }

    private func read(_ event: CGEvent) -> CapturedEvent { CapturedEvent(event, event.type, movement: .deltas) }

    // MARK: Reading

    func testKeys() {
        XCTAssertEqual(read(key(0, true)), .input(.key(0x070004, isDown: true), .key(usage: 0x070004, isDown: true, isRepeat: false)))
        let again = key(0, true)
        again.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        XCTAssertEqual(read(again), .input(.key(0x070004, isDown: true, isRepeat: true), .key(usage: 0x070004, isDown: true, isRepeat: true)))
        XCTAssertEqual(read(key(0, false)), .input(.key(0x070004, isDown: false), .key(usage: 0x070004, isDown: false, isRepeat: false)))
    }

    /// Mission Control, for example. The router still has to know it, so that its release goes where its press went.
    func testAKeyWithoutAUsageIsKnownButNotSent() {
        guard case .input(.key(let one, isDown: true, isRepeat: false), nil) = read(key(160, true)),
              case .input(.key(let same, isDown: false, isRepeat: false), nil) = read(key(160, false)),
              case .input(.key(let other, _, _), nil) = read(key(177, true)) else { return XCTFail("it can't be sent") }
        XCTAssertEqual(one, same)
        XCTAssertNotEqual(one, other)
        XCTAssertNil(KeyMap.keyCode(forUsage: one))
    }

    func testTheShortcut() {
        let all: UInt64 = 0x40000 | 0x80000 | 0x100000
        XCTAssertEqual(read(key(40, true, all)), .input(.switchShortcut, nil))
        let again = key(40, true, all)
        again.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        for event in [again, key(40, false, all), key(40, true, 0x100000), key(40, true, all | 0x20000), key(0, true, all)] {
            if case .input(.switchShortcut, _) = read(event) { XCTFail("only its press, and only with these three keys") }
        }
    }

    func testModifiersGoDownAndUp() {
        for (code, usage, flags) in [(56, 0x0700E1, 0x20002), (60, 0x0700E5, 0x20004), (59, 0x0700E0, 0x40001), (62, 0x0700E4, 0x42000),
                                     (58, 0x0700E2, 0x80020), (61, 0x0700E6, 0x80040), (55, 0x0700E3, 0x100008), (54, 0x0700E7, 0x100010),
                                     (63, 0x0C029D, 0x800000)] as [(UInt16, UInt32, UInt64)] {
            for (isDown, flags) in [(true, flags), (false, 0)] {
                let event = key(code, isDown, flags)
                event.type = .flagsChanged
                XCTAssertEqual(read(event), .input(.key(usage, isDown: isDown), .key(usage: usage, isDown: isDown, isRepeat: false)), "\(code)")
            }
        }
        // The left one goes up while the right one stays down.
        let event = key(56, false, 0x20004)
        event.type = .flagsChanged
        XCTAssertEqual(read(event), .input(.key(0x0700E1, isDown: false), .key(usage: 0x0700E1, isDown: false, isRepeat: false)))
    }

    func testCapsLockIsAState() {
        for (isOn, flags) in [(true, 0x10000), (false, 0)] as [(Bool, UInt64)] {
            let event = key(57, true, flags)
            event.type = .flagsChanged
            XCTAssertEqual(read(event), .capsLock(isOn: isOn))
        }
    }

    func testMediaKeys() {
        func event(_ code: Int, _ state: Int, subtype: Int16 = 8, isRepeat: Bool = false) -> CapturedEvent {
            read(Played(.mediaKey(code, isDown: state == 0xA, isRepeat: isRepeat), flags: 0).event(from: source)!)
        }
        XCTAssertEqual(event(0, 0xA), .input(.key(0x0C00E9, isDown: true), .key(usage: 0x0C00E9, isDown: true, isRepeat: false)))
        XCTAssertEqual(event(16, 0xB), .input(.key(0x0C00CD, isDown: false), .key(usage: 0x0C00CD, isDown: false, isRepeat: false)))
        XCTAssertEqual(event(1, 0xA, isRepeat: true),
                       .input(.key(0x0C00EA, isDown: true, isRepeat: true), .key(usage: 0x0C00EA, isDown: true, isRepeat: true)))
        // Brightness has its own way, and the light of the MacBook's keys stays with the MacBook.
        for code in [2, 3, 21, 22] { XCTAssertEqual(event(code, 0xA), .notShared) }
    }

    func testBrightnessAsOrdinaryKeysHasItsOwnWay() {
        for code in [144, 145] as [UInt16] { XCTAssertEqual(read(key(code, true)), .notShared) }
    }

    func testMovementsAndButtons() {
        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!
        move.setIntegerValueField(.mouseEventDeltaX, value: 3)
        move.setIntegerValueField(.mouseEventDeltaY, value: -2)
        for type in [CGEventType.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged] {
            move.type = type
            XCTAssertEqual(read(move), .input(.move, .move(dx: 3, dy: -2)))
        }
        let click = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: .zero, mouseButton: .right)!
        click.setIntegerValueField(.mouseEventClickState, value: 2)
        XCTAssertEqual(read(click), .input(.button(1, isDown: true), .button(number: 1, isDown: true, clickCount: 2)))
        XCTAssertEqual(CapturedEvent(click, .tapDisabledByTimeout, movement: .deltas), .notShared)
    }

    // MARK: Writing what was read

    func testScrollStepsSurvive() throws {
        for (phase, momentum) in [(GesturePhase.began, GesturePhase.none), (.changed, .none), (.ended, .none), (.mayBegin, .none),
                                  (.cancelled, .none), (.none, .began), (.none, .changed), (.none, .ended), (.none, .none)] {
            let step = ScrollStep(lineX: -1, lineY: 2, pointX: 3, pointY: -14, fixedX: 0.25, fixedY: -1.5, isContinuous: phase != .none || momentum != .none,
                                  phase: phase, momentum: momentum)
            let event = try XCTUnwrap(Played(.scroll(step, at: CGPoint(x: 5, y: 6)), flags: 0x100000).event(from: source))
            XCTAssertEqual(read(event), .input(.scroll(phase: phase, momentum: momentum), .scroll(step)))
            XCTAssertEqual(event.location, CGPoint(x: 5, y: 6))
            XCTAssertTrue(event.flags.contains(.maskCommand))
        }
        // macOS has no such momentum, so the last step says that it is over.
        let cut = ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: 0, fixedX: 0, fixedY: 0, isContinuous: true, phase: .none, momentum: .cancelled)
        let event = try XCTUnwrap(Played(.scroll(cut, at: .zero), flags: 0).event(from: source))
        XCTAssertEqual(read(event), .input(.scroll(phase: .none, momentum: .ended), .scroll(ScrollStep(
            lineX: 0, lineY: 0, pointX: 0, pointY: 0, fixedX: 0, fixedY: 0, isContinuous: true, phase: .none, momentum: .ended))))
    }

    func testPlayedMovementsAndButtons() throws {
        let place = CGPoint(x: 10.25, y: 20.5)
        for (button, type) in [(nil, CGEventType.mouseMoved), (0, .leftMouseDragged), (1, .rightMouseDragged), (4, .otherMouseDragged)] as [(UInt8?, CGEventType)] {
            let event = try XCTUnwrap(Played(.move(to: place, dx: 3, dy: -4, button: button), flags: 0).event(from: source))
            XCTAssertEqual(event.type, type)
            XCTAssertEqual(event.location, place)
            XCTAssertEqual(read(event), .input(.move, .move(dx: 3, dy: -4)))
        }
        for number in [0, 1, 2, 5] as [UInt8] {
            for isDown in [true, false] {
                let event = try XCTUnwrap(Played(.button(number, isDown: isDown, clickCount: 2, at: place), flags: 0).event(from: source))
                XCTAssertEqual(read(event), .input(.button(number, isDown: isDown), .button(number: number, isDown: isDown, clickCount: 2)))
            }
        }
    }

    func testPlayedKeys() throws {
        let shift = try XCTUnwrap(Played(.key(56, isDown: true, isRepeat: false), flags: 0x20002).event(from: source))
        XCTAssertEqual(shift.type, .flagsChanged)
        XCTAssertEqual(read(shift), .input(.key(0x0700E1, isDown: true), .key(usage: 0x0700E1, isDown: true, isRepeat: false)))
        let up = try XCTUnwrap(Played(.key(56, isDown: false, isRepeat: false), flags: 0).event(from: source))
        XCTAssertEqual(read(up), .input(.key(0x0700E1, isDown: false), .key(usage: 0x0700E1, isDown: false, isRepeat: false)))
        let caps = try XCTUnwrap(Played(.key(57, isDown: true, isRepeat: false), flags: 0x10000).event(from: source))
        XCTAssertEqual(read(caps), .capsLock(isOn: true))
        let letter = try XCTUnwrap(Played(.key(0, isDown: true, isRepeat: true), flags: 0x20002).event(from: source))
        XCTAssertEqual(letter.type, .keyDown)
        XCTAssertTrue(letter.flags.contains(.maskShift))
        XCTAssertEqual(read(letter), .input(.key(0x070004, isDown: true, isRepeat: true), .key(usage: 0x070004, isDown: true, isRepeat: true)))
        // Apps tell an arrow from a letter by these.
        let arrow = try XCTUnwrap(Played(.key(123, isDown: true, isRepeat: false), flags: 0).event(from: source))
        XCTAssertTrue(arrow.flags.isSuperset(of: [.maskNumericPad, .maskSecondaryFn]))
    }

    func testCapturedKeysAreInNoText() {
        for text in ["\(read(key(0, true)))", String(reflecting: read(key(0, true)))] { XCTAssertFalse(text.contains("4"), text) }
    }
}
