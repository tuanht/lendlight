import CableCore
import XCTest

final class InputEventTests: XCTestCase {
    private static let step = ScrollStep(lineX: -1, lineY: 3, pointX: 0.5, pointY: -12.25, fixedX: 0.125, fixedY: -1.75,
                                         isContinuous: true, phase: .changed, momentum: .none)
    private static let gesture = GestureStep(kind: .swipeSideways, phase: .changed, amount: 0.25, velocityX: -1.5, velocityY: 1)
    private static let events: [InputEvent] = [
        .enter(edge: .right, position: 0.375), .enter(edge: .left, position: nil), .move(dx: 0.25, dy: -1.5), .button(number: 2, isDown: true, clickCount: 3),
        .scroll(step), .key(usage: 0x0700E3, isDown: true, isRepeat: false), .releaseAll, .alive, .played(sequence: .max),
        .pushedBack(position: 0.625), .stopped, .gesture(gesture),
    ]

    /// Until the trackpad has passed its test on both Macs.
    func testSharingIsOffByDefault() { XCTAssertFalse(InputDefaults.share) }

    func testOtherDefaults() {
        XCTAssertEqual(InputDefaults.push, 20)
        XCTAssertEqual(InputDefaults.aliveEvery, 0.1)
        XCTAssertEqual(InputDefaults.silence, 0.4)
    }

    func testEventsRoundTrip() throws {
        for event in Self.events {
            let packet = InputPacket(sequence: 0xFEDC_BA98, nanos: 0x0123_4567_89AB_CDEF, event: event)
            XCTAssertEqual(try InputPacket(decoding: packet.encoded()), packet)
            XCTAssertLessThanOrEqual(packet.encoded().count, 256)
        }
    }

    func testEveryPhaseAndEdgeRoundTrips() throws {
        for phase in [GesturePhase.none, .mayBegin, .began, .changed, .ended, .cancelled] {
            var step = Self.step
            step.phase = phase
            step.momentum = phase
            XCTAssertEqual(try decoded(.scroll(step)), .scroll(step))
        }
        for edge in [ScreenEdge.left, .right, .top, .bottom] {
            for position in [0.0, 1] {
                XCTAssertEqual(try decoded(.enter(edge: edge, position: position)), .enter(edge: edge, position: position))
            }
        }
    }

    func testGestureRoundTrip() throws {
        for kind in [GestureKind.magnify, .rotate, .smartMagnify, .swipeSideways, .swipeUpDown, .spread] {
            for phase in [GesturePhase.none, .mayBegin, .began, .changed, .ended, .cancelled] {
                let step = GestureStep(kind: kind, phase: phase, amount: -0.375, velocityX: 1234.5, velocityY: -0.1)
                XCTAssertEqual(try decoded(.gesture(step)), .gesture(step))
            }
        }
        for bad in [Double.nan, .signalingNaN, .infinity, -.infinity, .greatestFiniteMagnitude, -1e300, 1_000_001] {
            for step in [GestureStep(kind: .magnify, phase: .changed, amount: bad, velocityX: 0, velocityY: 0),
                         GestureStep(kind: .magnify, phase: .changed, amount: 0, velocityX: bad, velocityY: 0),
                         GestureStep(kind: .magnify, phase: .changed, amount: 0, velocityX: 0, velocityY: bad)] {
                assertMalformed(InputPacket(sequence: 1, nanos: 2, event: .gesture(step)).encoded(), "\(step)")
            }
        }
    }

    /// The wire format in full, because another program has to be able to send it.
    func testLayout() {
        let head: [UInt8] = [4, 3, 2, 1, 8, 7, 6, 5, 4, 3, 2, 1]
        let expected: [(InputEvent, [UInt8])] = [
            (.enter(edge: .bottom, position: 1), [1] + head + [3, 0, 0, 0, 0, 0, 0, 0xF0, 0x3F]),
            (.enter(edge: .right, position: nil), [1] + head + [1, 0, 0, 0, 0, 0, 0, 0xF0, 0xBF]),
            (.move(dx: 0.25, dy: -1.5), [2] + head + [0, 0, 0, 0, 0, 0, 0xD0, 0x3F, 0, 0, 0, 0, 0, 0, 0xF8, 0xBF]),
            (.button(number: 1, isDown: true, clickCount: 2), [3] + head + [1, 1, 2]),
            (.key(usage: 0x0700E3, isDown: true, isRepeat: false), [5] + head + [0xE3, 0, 7, 0, 1, 0]),
            (.releaseAll, [6] + head), (.alive, [7] + head),
            (.played(sequence: 0x0A0B_0C0D), [8] + head + [0x0D, 0x0C, 0x0B, 0x0A]),
            (.pushedBack(position: 0), [9] + head + [0, 0, 0, 0, 0, 0, 0, 0]),
            (.stopped, [10] + head),
            (.gesture(Self.gesture), [11] + head + [3, 3, 0, 0, 0, 0, 0, 0, 0xD0, 0x3F, 0, 0, 0, 0, 0, 0, 0xF8, 0xBF,
                                                    0, 0, 0, 0, 0, 0, 0xF0, 0x3F]),
        ]
        for (event, bytes) in expected {
            let packet = InputPacket(sequence: 0x0102_0304, nanos: 0x0102_0304_0506_0708, event: event)
            XCTAssertEqual([UInt8](packet.encoded()), bytes, "\(event)")
        }
        let scroll = [UInt8](InputPacket(sequence: 0x0102_0304, nanos: 0x0102_0304_0506_0708, event: .scroll(Self.step)).encoded())
        XCTAssertEqual(scroll.count, 56)
        XCTAssertEqual(Array(scroll[..<21]), [4] + head + [0xFF, 0xFF, 0xFF, 0xFF, 3, 0, 0, 0])
        XCTAssertEqual(Array(scroll[21 ..< 29]), [0, 0, 0, 0, 0, 0, 0xE0, 0x3F], "pointX")
        XCTAssertEqual(Array(scroll[53...]), [1, 3, 0], "isContinuous, phase, momentum")
    }

    func testBadPacketsThrow() {
        for event in Self.events {
            let good = InputPacket(sequence: 1, nanos: 2, event: event).encoded()
            assertMalformed(good + [0], "one byte too many: \(event)")
            for count in 0 ..< good.count { assertMalformed(good.prefix(count), "\(count) bytes of \(event)") }
        }
        let alive = InputPacket(sequence: 1, nanos: 2, event: .alive).encoded()
        for kind in [0, 12, 255] as [UInt8] { assertMalformed(changing(alive, at: 0, to: kind), "kind \(kind)") }
        assertMalformed(alive + Data(count: 300), "more than 256 bytes")
        assertMalformed(Data(count: 257), "more than 256 bytes")

        for phase in [6, 9, 255] as [UInt8] {
            let scroll = InputPacket(sequence: 1, nanos: 2, event: .scroll(Self.step)).encoded()
            assertMalformed(changing(scroll, at: 54, to: phase), "phase \(phase)")
            assertMalformed(changing(scroll, at: 55, to: phase), "momentum \(phase)")
            assertMalformed(changing(scroll, at: 53, to: phase), "isContinuous \(phase)")
            let gesture = InputPacket(sequence: 1, nanos: 2, event: .gesture(Self.gesture)).encoded()
            assertMalformed(changing(gesture, at: 13, to: phase), "gesture kind \(phase)")
            assertMalformed(changing(gesture, at: 14, to: phase), "gesture phase \(phase)")
        }
        let enter = InputPacket(sequence: 1, nanos: 2, event: .enter(edge: .left, position: 0)).encoded()
        assertMalformed(changing(enter, at: 13, to: 4), "edge 4")
        let button = InputPacket(sequence: 1, nanos: 2, event: .button(number: 0, isDown: true, clickCount: 1)).encoded()
        assertMalformed(changing(button, at: 14, to: 2), "isDown 2")
        let key = InputPacket(sequence: 1, nanos: 2, event: .key(usage: 0x070004, isDown: true, isRepeat: true)).encoded()
        assertMalformed(changing(key, at: 17, to: 2), "isDown 2")
        assertMalformed(changing(key, at: 18, to: 255), "isRepeat 255")
    }

    func testBadNumbersThrow() {
        for bad in [Double.nan, .signalingNaN, .infinity, -.infinity, .greatestFiniteMagnitude, -1e300, 1_000_001] {
            var events: [InputEvent] = [.move(dx: bad, dy: 0), .move(dx: 0, dy: bad), .enter(edge: .left, position: bad),
                                        .pushedBack(position: bad)]
            for field in [\ScrollStep.pointX, \.pointY, \.fixedX, \.fixedY] {
                var step = Self.step
                step[keyPath: field] = bad
                events.append(.scroll(step))
            }
            for event in events { assertMalformed(InputPacket(sequence: 1, nanos: 2, event: event).encoded(), "\(event)") }
        }
        for position in [-0.001, 1.001] {
            assertMalformed(InputPacket(sequence: 1, nanos: 2, event: .enter(edge: .left, position: position)).encoded(), "\(position)")
            assertMalformed(InputPacket(sequence: 1, nanos: 2, event: .pushedBack(position: position)).encoded(), "\(position)")
        }
    }

    /// A payload can be a slice, whose first index isn't 0.
    func testASliceIsRead() throws {
        let packet = InputPacket(sequence: 1, nanos: 2, event: .move(dx: 0.25, dy: 1))
        XCTAssertEqual(try InputPacket(decoding: (Data([9, 9, 9]) + packet.encoded()).dropFirst(3)), packet)
    }

    func testRandomBytesNeverCrash() {
        for _ in 0 ..< 20_000 {
            var bytes = Data((0 ..< Int.random(in: 0 ... 70)).map { _ in UInt8.random(in: 0 ... 255) })
            if !bytes.isEmpty { bytes[0] = UInt8.random(in: 0 ... 12) }
            if let packet = try? InputPacket(decoding: bytes) { XCTAssertEqual(packet.encoded(), bytes) }
        }
    }

    func testOppositeEdges() {
        XCTAssertEqual(ScreenEdge.left.opposite, .right)
        XCTAssertEqual(ScreenEdge.right.opposite, .left)
        XCTAssertEqual(ScreenEdge.top.opposite, .bottom)
        XCTAssertEqual(ScreenEdge.bottom.opposite, .top)
    }

    /// A key is what the user types, so it must not get into a log by accident.
    func testNoTextShowsWhatWasTyped() {
        struct Outer { let name = "outer", event: InputEvent, packet: InputPacket, both: [String: InputEvent?] }
        let events: [(InputEvent, String)] = [
            (.enter(edge: .top, position: 0.734), "enter"), (.move(dx: 734, dy: 734), "move"),
            (.button(number: 73, isDown: true, clickCount: 73), "button"), (.scroll(Self.step), "scroll"),
            (.key(usage: 734, isDown: true, isRepeat: true), "key"), (.releaseAll, "releaseAll"), (.alive, "alive"),
            (.played(sequence: 734), "played"), (.pushedBack(position: 0.734), "pushedBack"), (.stopped, "stopped"),
            (.gesture(GestureStep(kind: .rotate, phase: .changed, amount: 0.734, velocityX: 734, velocityY: -734.5)), "gesture"),
        ]
        for (event, kind) in events {
            let packet = InputPacket(sequence: 734, nanos: 734, event: event)
            var held = HeldInput()
            held.note(event)
            XCTAssertEqual("\(event)", kind)
            XCTAssertEqual("\(packet)", "InputPacket(\(kind))")
            for text in texts(of: event) + texts(of: packet) + texts(of: Outer(event: event, packet: packet, both: ["a": event]))
                + texts(of: [event]) + texts(of: held) + texts(of: Optional(packet) as Any) {
                XCTAssertFalse(showsContent(text), text)
            }
        }
        // The check has to find a leak in every form, and nothing in an address.
        for leak in [734, 734.0, 0.734, -734.5, [UInt8(73)], Self.step] as [Any] {
            for text in texts(of: leak) { XCTAssertTrue(showsContent(text), text) }
        }
        for harmless in ["0x0000000734", "0x73a4", "1734.5", "0.17340"] { XCTAssertFalse(showsContent(harmless), harmless) }
        var router = InputRouter()
        router.begin(held: [734], buttons: [73])
        for captured in [.key(735, isDown: true), .button(74, isDown: true)] as [InputRouter.Captured] {
            _ = router.handle(captured)
            for text in texts(of: captured) + texts(of: [captured]) { XCTAssertFalse(showsContent(text), text) }
        }
        for text in texts(of: router) { XCTAssertFalse(showsContent(text), text) }
    }

    // MARK: Helpers

    /// Whether one of the numbers in `testNoTextShowsWhatWasTyped` is there. As whole numbers, because Swift also prints
    /// addresses. With simple boundaries, because by default `734.0`, `0.734` and `-12.25` count as one word each.
    private func showsContent(_ text: String) -> Bool {
        text.contains(#/\b(73|74|734|735|12)\b/#.wordBoundaryKind(.simple))
    }

    /// Everything that Swift can make of a value for a log.
    private func texts(of value: Any) -> [String] {
        var dumped = ""
        dump(value, to: &dumped)
        return ["\(value)", String(describing: value), String(reflecting: value), dumped]
    }

    private func decoded(_ event: InputEvent) throws -> InputEvent {
        try InputPacket(decoding: InputPacket(sequence: 1, nanos: 2, event: event).encoded()).event
    }

    private func changing(_ data: Data, at index: Int, to byte: UInt8) -> Data {
        var data = data
        data[index] = byte
        return data
    }

    private func assertMalformed(_ data: Data, _ what: String) {
        XCTAssertThrowsError(try InputPacket(decoding: data), what) { XCTAssertEqual($0 as? WireError, .malformed, what) }
    }
}
