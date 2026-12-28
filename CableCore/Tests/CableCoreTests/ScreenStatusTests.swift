import CableCore
import XCTest

final class ScreenStatusTests: XCTestCase {
    private func payload(_ json: String, kind: UInt8 = 2) -> Data { Data([kind, 0, 0, 0]) + Data(json.utf8) }

    func testLayoutIsTheDocumentedOne() throws {
        for (status, name) in [(ScreenStatus.active, "active"), (.locked, "locked"), (.asleep, "asleep"), (.noPicture, "noPicture")] {
            XCTAssertEqual(status.encoded(), payload("{\"screen\":\"\(name)\"}"))
            XCTAssertEqual(try ScreenStatus(decoding: status.encoded()), status)
        }
    }

    func testReadsASliceAndIgnoresOtherKeys() throws {
        let data = Data([9]) + payload("{\"later\": 1, \"screen\": \"locked\"}")
        XCTAssertEqual(try ScreenStatus(decoding: data.dropFirst()), .locked)
    }

    func testOtherKindsAreNotIts() throws {
        XCTAssertNil(try ScreenStatus(decoding: PictureChecksum(number: 1, hash: Data(count: 32)).encoded()))
        XCTAssertNil(try ScreenStatus(decoding: payload("{\"screen\":\"active\"}", kind: 3)))
        XCTAssertNil(try PictureChecksum(decoding: ScreenStatus.active.encoded()))
    }

    func testMalformedOnesThrow() {
        let long = "{\"screen\":\"active\",\"x\":\"\(String(repeating: "x", count: 4096))\"}"
        for bad in ["", "{}", "[]", "\"active\"", "{\"screen\":1}", "{\"screen\":\"dimmed\"}", "{\"screen\":\"active\"", long] {
            XCTAssertThrowsError(try ScreenStatus(decoding: payload(bad)), bad.prefix(30).description)
        }
        for bad in [Data(), Data([2, 0, 0])] { XCTAssertThrowsError(try ScreenStatus(decoding: bad)) }
    }
}
