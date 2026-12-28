import CableCore
import CryptoKit
import XCTest

final class InputLineTests: XCTestCase {
    private func pair() throws -> (mac: InputLine, iMac: InputLine) {
        let there = SymmetricKey(size: .bits256), back = SymmetricKey(size: .bits256)
        return (InputLine(sendKey: there, receiveKey: back), InputLine(sendKey: back, receiveKey: there))
    }

    func testPacketsAreNumberedAndArrive() throws {
        let (mac, iMac) = try pair()
        for number in 1 ... 3 as ClosedRange<UInt32> {
            let (packet, message) = try mac.seal(.move(dx: 0.25, dy: 1), nanos: 7)
            XCTAssertEqual(packet, InputPacket(sequence: number, nanos: 7, event: .move(dx: 0.25, dy: 1)))
            XCTAssertEqual(message.type, .input)
            XCTAssertEqual(try iMac.open(message.payload), packet)
        }
        let (_, answer) = try iMac.seal(.played(sequence: 3), nanos: 8)
        XCTAssertEqual(try mac.open(answer.payload).event, .played(sequence: 3))
    }

    /// The iMac plays nothing that only an iMac says, and the other way round.
    func testEachSideHasItsOwnEvents() throws {
        let step = ScrollStep(lineX: 0, lineY: 0, pointX: 0, pointY: 0, fixedX: 0, fixedY: 0, isContinuous: true, phase: .began, momentum: .none)
        let gesture = GestureStep(kind: .magnify, phase: .began, amount: 0, velocityX: 0, velocityY: 0)
        let fromMac: [InputEvent] = [.enter(edge: .left, position: 0), .move(dx: 0, dy: 0), .button(number: 0, isDown: true, clickCount: 1),
                                     .scroll(step), .key(usage: 0x070004, isDown: true, isRepeat: false), .releaseAll, .gesture(gesture)]
        let fromIMac: [InputEvent] = [.played(sequence: 1), .pushedBack(position: 0), .stopped]
        for event in fromMac { XCTAssertTrue(event.isFrom(.sender) && !event.isFrom(.receiver), "\(event)") }
        for event in fromIMac { XCTAssertTrue(event.isFrom(.receiver) && !event.isFrom(.sender), "\(event)") }
        XCTAssertTrue(InputEvent.alive.isFrom(.sender) && InputEvent.alive.isFrom(.receiver))
    }
}
