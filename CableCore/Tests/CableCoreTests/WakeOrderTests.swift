import CableCore
import XCTest

final class WakeOrderTests: XCTestCase {
    func testAWakeWithoutASleepHappensOnce() {
        var order = WakeOrder()
        XCTAssertEqual(order.wake(at: 0), .now)
    }

    func testAWakeWaitsForTheSleepThatIsUnderWay() {
        var order = WakeOrder()
        order.sleepStarted()
        XCTAssertEqual(order.wake(at: 1), .notNow)
        XCTAssertEqual(order.sleepEnded(at: 2), .nowAndAgain(after: 2))
    }

    func testAWakeThatIsNoLongerWantedIsForgotten() {
        var order = WakeOrder()
        order.sleepStarted()
        _ = order.wake(at: 1)
        order.letGo()
        XCTAssertEqual(order.sleepEnded(at: 2), .notNow)
        XCTAssertEqual(WakeOrder().isSleepUnderWay, false)
        XCTAssertFalse(order.isSleepUnderWay)
    }

    /// The program is done before the screen is really off.
    func testAWakeSoonAfterASleepHappensTwice() {
        var order = WakeOrder()
        order.sleepStarted()
        XCTAssertEqual(order.sleepEnded(at: 10), .notNow)
        XCTAssertEqual(order.wake(at: 11), .nowAndAgain(after: 2))
        XCTAssertEqual(order.wake(at: 15), .now)
    }
}
