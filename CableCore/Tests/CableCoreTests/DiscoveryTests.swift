import CableCore
import dnssd
import Network
import XCTest

final class DiscoveryTests: XCTestCase {
    func testAnnouncementRoundTrip() {
        let announcement = Announcement(id: "66687aadf862bd77", state: .busy)
        XCTAssertEqual(announcement.record.dictionary, ["v": "1", "id": "66687aadf862bd77", "state": "busy"])
        XCTAssertEqual(Announcement(announcement.record), announcement)
    }

    /// Anybody on the cable can announce anything.
    func testBadAnnouncementsAreIgnored() {
        let good = ["v": "1", "id": "66687aadf862bd77", "state": "ready"]
        XCTAssertNotNil(Announcement(NWTXTRecord(good)))
        for (key, value) in [("id", ""), ("id", "66687aadf862bd7"), ("id", "66687AADF862BD77"), ("id", "../../../../etc/"),
                             ("state", "asleep"), ("state", "")] {
            XCTAssertNil(Announcement(NWTXTRecord(good.merging([key: value]) { $1 })), "\(key)=\(value)")
        }
        XCTAssertNil(Announcement(NWTXTRecord()))
    }

    /// The handshake says which side needs an update, so the entry must not disappear.
    func testANewerVersionIsStillFound() {
        XCTAssertNotNil(Announcement(NWTXTRecord(["v": "2", "id": "66687aadf862bd77", "state": "ready"])))
    }

    func testOnlyARefusalByPolicyIsAProblem() {
        XCTAssertEqual(SearchProblem(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))), .localNetworkRefused)
        XCTAssertNil(SearchProblem(.dns(DNSServiceErrorType(kDNSServiceErr_NoSuchName))))
        XCTAssertNil(SearchProblem(.posix(.ENETDOWN)))
    }

    /// An iMac that was renamed or crashed can leave its old entry behind for a while.
    func testAnOutdatedEntryGoesBehindTheOthers() {
        var order = EntryOrder<String>()
        XCTAssertEqual(order.sorted(["old", "new"]), ["old", "new"])
        order.failed("old")
        XCTAssertEqual(order.sorted(["old", "new"]), ["new", "old"])
        order.failed("new")
        XCTAssertEqual(order.sorted(["new", "old"]), ["old", "new"], "the one that failed longest ago is next")
        order.keep(["old"])
        XCTAssertEqual(order.sorted(["old", "new"]), ["new", "old"], "an entry that went away and came back is new")
    }

    func testAReadyEntryWinsOverAnOutdatedBusyOne() {
        struct Entry: Hashable { let name, id: String, isReady: Bool }
        let old = Entry(name: "old", id: "a", isReady: false), live = Entry(name: "live", id: "a", isReady: true)
        let second = Entry(name: "second", id: "a", isReady: true), other = Entry(name: "other", id: "b", isReady: false)
        var order = EntryOrder<Entry>()
        func names(_ entries: [Entry]) -> [String] { order.chosen([entries], name: \.name, id: \.id, isReady: \.isReady).map(\.name) }
        // Bonjour gives them in any order.
        XCTAssertEqual(names([old, live, other]), ["live", "other"])
        XCTAssertEqual(names([other, live, old]), ["live", "other"])
        XCTAssertEqual(names([old]), ["old"])
        order.failed(live)
        XCTAssertEqual(names([old, live]), ["live"], "a busy one is never tried, so it must not hide this one")
        XCTAssertEqual(names([live, second]), ["second"])
    }

    func testTheFirstCableWinsInAnyOrderOfItsEntries() {
        struct Entry: Hashable { let cable, name, id: String }
        let bridge = ["b", "c", "a"].map { Entry(cable: "bridge0", name: $0, id: $0) }
        let ethernet = ["c", "a", "b"].map { Entry(cable: "en5", name: $0, id: $0) }
        var order = EntryOrder<Entry>()
        func chosen(_ cables: [[Entry]]) -> [String] {
            order.chosen(cables, name: \.name, id: \.id) { _ in true }.map { "\($0.cable) \($0.name)" }
        }
        for _ in 0 ..< 50 {
            XCTAssertEqual(chosen([bridge.shuffled(), ethernet.shuffled()]), ["bridge0 a", "bridge0 b", "bridge0 c"])
        }
        XCTAssertEqual(chosen([ethernet, bridge]), ["en5 a", "en5 b", "en5 c"])
        order.failed(bridge[2])
        XCTAssertEqual(chosen([bridge, ethernet]), ["bridge0 b", "bridge0 c", "en5 a"], "only what failed uses the other cable")
    }

    func testAProblemStaysUntilReady() {
        let denied = NWError.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))
        var problems = SearchProblems()
        XCTAssertNil(problems.current)
        problems.report(denied, on: "bridge0")
        problems.report(.posix(.ENETDOWN), on: "bridge0")
        XCTAssertEqual(problems.current, .localNetworkRefused, "another error doesn't solve it")
        problems.ready(on: "en5")
        XCTAssertEqual(problems.current, .localNetworkRefused, "another cable")
        problems.ready(on: "bridge0")
        XCTAssertNil(problems.current)
        problems.report(denied, on: "bridge0")
        problems.keep(["en5"])
        XCTAssertNil(problems.current, "the cable is gone")
    }

    /// Looking takes longer than a refresh lasts, and the receiver reads every frame on its queue.
    func testLookingForCablesDoesNotHoldTheQueueUp() {
        let queue = DispatchQueue(label: "frames"), isLooking = DispatchSemaphore(value: 0), mayEnd = DispatchSemaphore(value: 0)
        let checked = expectation(description: "checked")
        checked.assertForOverFulfill = false
        let watch = CableWatch(queue: queue) {
            isLooking.signal()
            mayEnd.wait()
            return []
        } check: { _ in
            dispatchPrecondition(condition: .onQueue(queue))
            checked.fulfill()
        }
        XCTAssertEqual(isLooking.wait(timeout: .now() + 5), .success)
        let isFree = DispatchSemaphore(value: 0)
        queue.async { isFree.signal() }
        XCTAssertEqual(isFree.wait(timeout: .now() + 5), .success)
        for _ in 0 ..< 100 { mayEnd.signal() }
        wait(for: [checked], timeout: 5)
        queue.sync { watch.cancel() }
    }

    func testNoCheckComesAfterTheEnd() {
        let queue = DispatchQueue(label: "frames"), isLooking = DispatchSemaphore(value: 0), mayEnd = DispatchSemaphore(value: 0)
        let checked = expectation(description: "checked")
        checked.isInverted = true
        let watch = CableWatch(queue: queue) {
            isLooking.signal()
            mayEnd.wait()
            return []
        } check: { _ in checked.fulfill() }
        XCTAssertEqual(isLooking.wait(timeout: .now() + 5), .success)
        queue.sync { watch.cancel() }
        for _ in 0 ..< 100 { mayEnd.signal() }
        wait(for: [checked], timeout: 0.3)
    }

    /// So that a read can stop exactly where a message ends.
    func testTheDecoderSaysWhatIsMissing() throws {
        var decoder = MessageDecoder(limit: 4096)
        let bytes = Message(type: .hello, payload: Data(count: 20)).encoded()
        XCTAssertEqual(decoder.missing, 8)
        _ = try decoder.append(bytes.prefix(3))
        XCTAssertEqual(decoder.missing, 5)
        _ = try decoder.append(bytes.dropFirst(3).prefix(5))
        XCTAssertEqual(decoder.missing, 20)
        XCTAssertEqual(try decoder.append(bytes.suffix(20)).count, 1)
        XCTAssertEqual(decoder.missing, 8)
    }
}
