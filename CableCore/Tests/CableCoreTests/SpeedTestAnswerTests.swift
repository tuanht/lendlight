import CableCore
import XCTest

final class SpeedTestAnswerTests: XCTestCase {
    private let empty = Message(type: .speedTest, payload: Data())

    private func test(_ count: Int) -> Message { Message(type: .speedTest, payload: Data(count: count)) }

    func testRawValue() {
        XCTAssertEqual(MessageType.speedTest.rawValue, 14)
    }

    func testAnswersEachWithAnEmptyMessage() throws {
        var answer = SpeedTestAnswer()
        XCTAssertEqual(try answer.receive(test(1)), empty)
        XCTAssertEqual(try answer.receive(test(1_048_576)), empty)
    }

    func testRefusesWrongSizes() {
        for count in [0, 1_048_577] {
            var answer = SpeedTestAnswer()
            XCTAssertThrowsError(try answer.receive(test(count)), "\(count)") {
                guard case WireError.malformed = $0 else { return XCTFail("\($0)") }
            }
        }
    }

    func testRefusesATestAfterTheFirstMode() throws {
        var answer = SpeedTestAnswer()
        XCTAssertNil(try answer.receive(Message(type: .mode, payload: Data())))
        XCTAssertThrowsError(try answer.receive(test(1))) {
            guard case WireError.malformed = $0 else { return XCTFail("\($0)") }
        }
    }

    func testOthersAreNotForIt() throws {
        var answer = SpeedTestAnswer()
        XCTAssertNil(try answer.receive(Message(type: .heartbeat, payload: Data())))
        XCTAssertEqual(try answer.receive(test(1)), empty)
    }
}
