import CableCore
import XCTest

final class IMacFeaturesTests: XCTestCase {
    func testRoundTrip() throws {
        let data = IMacFeatures(brightness: true).encoded()
        XCTAssertEqual(Array(data.prefix(4)), [3, 0, 0, 0])
        XCTAssertEqual(String(decoding: data.dropFirst(4), as: UTF8.self), #"{"brightness":true}"#)
        XCTAssertEqual(try IMacFeatures(decoding: data), IMacFeatures(brightness: true))
    }

    func testMissingAndUnknownKeys() throws {
        let kind = Data([3, 0, 0, 0])
        XCTAssertEqual(try IMacFeatures(decoding: kind + Data(#"{"later":[1]}"#.utf8)), IMacFeatures(brightness: false))
        for text in ["", "[]", #"{"brightness":1}"#, #"{"x":""# + String(repeating: "a", count: 5000) + #""}"#] {
            XCTAssertThrowsError(try IMacFeatures(decoding: kind + Data(text.utf8)), text)
        }
        XCTAssertThrowsError(try IMacFeatures(decoding: Data([3])))
    }

    /// So the two kinds, and apps that know only one of them, don't get in each other's way.
    func testOtherKindsAreNil() throws {
        XCTAssertNil(try IMacFeatures(decoding: ScreenStatus.active.encoded()))
        XCTAssertNil(try ScreenStatus(decoding: IMacFeatures(brightness: true).encoded()))
        XCTAssertNil(try PictureChecksum(decoding: IMacFeatures(brightness: true).encoded()))
    }
}
