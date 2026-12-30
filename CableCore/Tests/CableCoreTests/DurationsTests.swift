import CableCore
import XCTest

final class DurationsTests: XCTestCase {
    /// The window shows `seconds(share: 0.5)` and the log shows `text`, so both have to take the same one of two.
    func testTextAndShareHaveTheSameMedianOfAnEvenCount() {
        var durations = Durations()
        durations.add(from: 0, to: 10_000_000)
        durations.add(from: 0, to: 50_000_000)
        XCTAssertEqual(durations.seconds(share: 0.5), 0.01)
        XCTAssertEqual(durations.text, "10.0 / 50.0 ms")
    }
}
