import CableCore
import XCTest

final class IMacFeaturesTests: XCTestCase {
    func testRoundTrip() throws {
        let data = IMacFeatures(brightness: true, input: false, gestures: false).encoded()
        XCTAssertEqual(Array(data.prefix(4)), [3, 0, 0, 0])
        XCTAssertEqual(String(decoding: data.dropFirst(4), as: UTF8.self), #"{"brightness":true,"gestures":false,"input":false}"#)
        for features in [IMacFeatures(brightness: true, input: false, gestures: false),
                         IMacFeatures(brightness: false, input: true, gestures: false),
                         IMacFeatures(brightness: false, input: true, gestures: true)] {
            XCTAssertEqual(try IMacFeatures(decoding: features.encoded()), features)
        }
    }

    func testMissingAndUnknownKeys() throws {
        let kind = Data([3, 0, 0, 0])
        XCTAssertEqual(try IMacFeatures(decoding: kind + Data(#"{"later":[1]}"#.utf8)),
                       IMacFeatures(brightness: false, input: false, gestures: false))
        // From an app that knows brightness, but not input yet.
        XCTAssertEqual(try IMacFeatures(decoding: kind + Data(#"{"brightness":true}"#.utf8)),
                       IMacFeatures(brightness: true, input: false, gestures: false))
        // From one that knows input, but would ignore gestures.
        XCTAssertEqual(try IMacFeatures(decoding: kind + Data(#"{"brightness":true,"input":true}"#.utf8)),
                       IMacFeatures(brightness: true, input: true, gestures: false))
        for text in ["", "[]", #"{"input":"yes"}"#, #"{"brightness":1}"#, #"{"gestures":1}"#, #"{"x":""# + String(repeating: "a", count: 5000) + #""}"#] {
            XCTAssertThrowsError(try IMacFeatures(decoding: kind + Data(text.utf8)), text)
        }
        XCTAssertThrowsError(try IMacFeatures(decoding: Data([3])))
    }

    /// So the two kinds, and apps that know only one of them, don't get in each other's way.
    func testOtherKindsAreNil() throws {
        XCTAssertNil(try IMacFeatures(decoding: ScreenStatus.active.encoded()))
        XCTAssertNil(try ScreenStatus(decoding: IMacFeatures(brightness: true, input: true, gestures: true).encoded()))
        XCTAssertNil(try PictureChecksum(decoding: IMacFeatures(brightness: true, input: true, gestures: true).encoded()))
    }
}
