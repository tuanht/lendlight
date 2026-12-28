import XCTest
import CableCore

final class MessageTests: XCTestCase {
    func testRoundTripSplitIntoSingleBytes() throws {
        let bytes = Message(type: .hello, payload: Data([1, 2, 3])).encoded()
        var decoder = MessageDecoder(limit: 4096), out: [Message] = []
        for b in bytes { out += try decoder.append(Data([b])) }
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].type, .hello)
        XCTAssertEqual(out[0].payload, Data([1, 2, 3]))
    }

    func testOversizedLengthIsRejectedFromHeaderAlone() {
        var decoder = MessageDecoder(limit: 4096)
        assertThrows(.tooLarge) { try decoder.append(Data([0xff, 0xff, 0xff, 0x7f, 1, 0, 0, 0])) }
    }

    func testUnknownTypeIsRejected() {
        var decoder = MessageDecoder(limit: 4096)
        assertThrows(.unknownType) { try decoder.append(Data([0, 0, 0, 0, 200, 0, 0, 0])) }
    }

    func testResetDropsHalfAMessage() throws {
        var decoder = MessageDecoder(limit: 4096)
        let bytes = Message(type: .frame, payload: Data(count: 100)).encoded()
        XCTAssertTrue(try decoder.append(bytes.prefix(50)).isEmpty)
        decoder.reset()
        XCTAssertEqual(try decoder.append(Message(type: .heartbeat, payload: Data()).encoded()).map(\.type), [.heartbeat])
    }

    func testHeaderIsLittleEndianLengthTypeAndThreeZeroBytes() {
        let bytes = Message(type: .ack, payload: Data(count: 0x0102)).encoded()
        XCTAssertEqual(Array(bytes.prefix(8)), [0x02, 0x01, 0, 0, 6, 0, 0, 0])
        XCTAssertEqual(bytes.count, 8 + 0x0102)
    }

    func testNonZeroReservedByteIsRejected() {
        for index in 5...7 {
            var header: [UInt8] = [0, 0, 0, 0, 1, 0, 0, 0]
            header[index] = 1
            var decoder = MessageDecoder(limit: 4096)
            assertThrows(.malformed) { try decoder.append(Data(header)) }
        }
    }

    func testPayloadAtLimitIsAcceptedAndOneByteMoreIsNot() throws {
        var decoder = MessageDecoder(limit: 4)
        let atLimit = Message(type: .status, payload: Data(count: 4))
        XCTAssertEqual(try decoder.append(atLimit.encoded()), [atLimit])
        assertThrows(.tooLarge) { try decoder.append(Message(type: .status, payload: Data(count: 5)).encoded()) }
    }

    func testNoLimitAllowsMoreThan64MiB() throws {
        var decoder = MessageDecoder(limit: .max)
        // 64 MiB is 0x04000000: the first header announces exactly that, the second one byte more.
        XCTAssertTrue(try decoder.append(Data([0, 0, 0, 4, 5, 0, 0, 0])).isEmpty)
        decoder.reset()
        assertThrows(.tooLarge) { try decoder.append(Data([1, 0, 0, 4, 5, 0, 0, 0])) }
    }

    func testRaisedLimitAppliesToTheNextMessage() throws {
        var decoder = MessageDecoder(limit: 4)
        let small = Message(type: .decision, payload: Data(count: 4))
        XCTAssertEqual(try decoder.append(small.encoded()), [small])
        decoder.limit = 100
        let large = Message(type: .frame, payload: Data(count: 100))
        XCTAssertEqual(try decoder.append(large.encoded()), [large])
    }

    func testSeveralMessagesAndAPartialOneAcrossChunksKeepOrder() throws {
        let sent = [
            Message(type: .mode, payload: Data([1])),
            Message(type: .goodbye, payload: Data()),
            Message(type: .input, payload: Data([2, 3])),
        ]
        let bytes = sent.reduce(Data()) { $0 + $1.encoded() }
        var decoder = MessageDecoder(limit: 4096)
        let first = try decoder.append(bytes.prefix(bytes.count - 1))
        let second = try decoder.append(bytes.suffix(1))
        XCTAssertEqual(first, Array(sent.prefix(2)))
        XCTAssertEqual(second, [sent[2]])
    }

    func testSlicesThatDoNotStartAtZero() throws {
        let sent = Message(type: .brightness, payload: Data([9, 8, 7]))
        let padded = Data([0xff, 0xff, 0xff]) + sent.encoded()
        var decoder = MessageDecoder(limit: 4096)
        var out = try decoder.append(padded[3..<8])
        out += try decoder.append(padded[8...])
        XCTAssertEqual(out, [sent])
        XCTAssertEqual(out[0].payload.startIndex, 0)
        XCTAssertEqual(Message(type: .brightness, payload: padded[11...]).encoded(), sent.encoded())
    }

    private func assertThrows(_ expected: WireError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () throws -> [Message]) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            XCTAssertEqual($0 as? WireError, expected, file: file, line: line)
        }
    }
}
