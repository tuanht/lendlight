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
