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

    func testReportComesOnceWithTheFirstMode() throws {
        var answer = SpeedTestAnswer()
        // Before the test, so it doesn't count.
        _ = try answer.receive(Message(type: .heartbeat, payload: Data()))
        answer.read(from: 1, to: 1.5, cpu: 0.5)
        _ = try answer.receive(test(1))
        answer.read(from: 2, to: 2.001, cpu: 0.001)
        // Only a part of a message.
        answer.read(from: 2.002, to: 2.004, cpu: 0.001)
        _ = try answer.receive(test(1))
        _ = try answer.receive(test(1))
        answer.read(from: 2.007, to: 2.010, cpu: 0.002)
        XCTAssertNil(answer.takeReport())

        // After the last answer, so it doesn't count either.
        answer.read(from: 2.5, to: 2.9, cpu: 0.4)
        _ = try answer.receive(Message(type: .mode, payload: Data()))
        answer.read(from: 3, to: 3.5, cpu: 0.5)
        XCTAssertEqual(answer.takeReport(),
                       "speed test: 3 answers in 10.0 ms, 6.0 ms of it working (4.0 ms of CPU time), 3 reads, longest 3.0 ms, longest wait 3.0 ms")
        XCTAssertNil(answer.takeReport())
    }

    func testReportWhenTheConnectionEndsDuringTheTest() throws {
        var answer = SpeedTestAnswer()
        _ = try answer.receive(test(1))
        answer.read(from: 0, to: 0.001, cpu: 0.001)
        XCTAssertNotNil(answer.takeReport(hasEnded: true))
        XCTAssertNil(answer.takeReport(hasEnded: true))
    }

    func testNoReportWithoutATest() throws {
        var answer = SpeedTestAnswer()
        _ = try answer.receive(Message(type: .mode, payload: Data()))
        answer.read(from: 0, to: 1, cpu: 1)
        XCTAssertNil(answer.takeReport(hasEnded: true))
    }
}
