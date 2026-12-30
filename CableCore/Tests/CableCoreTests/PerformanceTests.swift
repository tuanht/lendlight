import CableCore
import XCTest

final class PerformanceTests: XCTestCase {
    private func values(_ performance: Performance) -> [String] { performance.rows.map(\.value) }

    func testOnlyTheCableSpeedWithoutASecond() {
        XCTAssertEqual(Performance().rows.map(\.name), ["Cable speed"])
    }

    func testFourRowsDuringAPicture() {
        let performance = Performance(second: Performance.Second(delay: 0.0168, shown: 60, bytes: 400_000_000))
        XCTAssertEqual(performance.rows.map(\.name), ["Cable speed", "Picture delay", "Frame rate", "Data sent"])
        XCTAssertEqual(performance.rows.map(\.id), performance.rows.map(\.name))
    }

    func testCableSpeed() {
        let speeds = [(22.01e9, "22 Gbit/s"), (9.42e9, "9.4 Gbit/s"), (9.96e9, "10 Gbit/s"), (0.94e9, "0.9 Gbit/s")]
        for (bitsPerSecond, text) in speeds {
            XCTAssertEqual(values(Performance(cableSpeed: .measured(bitsPerSecond: bitsPerSecond))), [text])
        }
    }

    func testWithoutACableSpeed() {
        XCTAssertEqual(values(Performance(cableSpeed: .measuring)), ["Measuring…"])
        XCTAssertEqual(values(Performance(cableSpeed: .unknown)), ["–"])
        XCTAssertEqual(values(Performance(cableSpeed: .outdated)), ["Update Lendlight Display"])
    }

    func testNumbersOfASecond() {
        let second = Performance.Second(delay: 0.0168, shown: 60, bytes: 400_000_000)
        XCTAssertEqual(Array(values(Performance(second: second)).dropFirst()), ["17 ms", "60 fps", "3,200 Mbit/s"])
    }

    func testSecondOfAStillScreen() {
        let second = Performance.Second(delay: nil, shown: 0, bytes: 0)
        XCTAssertEqual(Array(values(Performance(second: second)).dropFirst()), ["–", "0 fps", "0 Mbit/s"])
    }
}
