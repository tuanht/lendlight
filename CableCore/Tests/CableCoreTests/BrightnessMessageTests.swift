import CableCore
import XCTest

final class BrightnessMessageTests: XCTestCase {
    func testMessagesRoundTrip() throws {
        let messages: [(BrightnessMessage, String)] = [
            (.source(level: 0.62, byKey: false), #"{"byKey":false,"kind":"source","level":0.62}"#),
            (.source(level: 0.5, byKey: true), #"{"byKey":true,"kind":"source","level":0.5}"#),
            (.noSource, #"{"kind":"noSource"}"#),
            (.step(count: 1, fine: false), #"{"count":1,"fine":false,"kind":"step"}"#),
            (.step(count: -1, fine: true), #"{"count":-1,"fine":true,"kind":"step"}"#),
            (.step(count: 1, fine: false, level: 0.25), #"{"count":1,"fine":false,"kind":"step","level":0.25}"#),
            (.changed(level: 0.75), #"{"kind":"changed","level":0.75}"#),
            (.showSettings, #"{"kind":"showSettings"}"#),
            (.hideSettings, #"{"kind":"hideSettings"}"#),
            (.state(automatic: .off, following: .following), #"{"automatic":"off","following":"following","kind":"state"}"#),
            (.state(automatic: .on, following: .none), #"{"automatic":"on","following":"none","kind":"state"}"#),
            (.state(automatic: .on, following: .failed), #"{"automatic":"on","following":"failed","kind":"state"}"#),
            (.state(automatic: .unknown, following: .paused), #"{"automatic":"unknown","following":"paused","kind":"state"}"#),
        ]
        for (message, json) in messages {
            XCTAssertEqual(String(decoding: message.encoded(), as: UTF8.self), json)
            XCTAssertEqual(try BrightnessMessage(decoding: message.encoded()), message)
        }
    }

    func testTheEndsOfTheSliderAreLevels() throws {
        for level in [0.0, 1] {
            let message = BrightnessMessage.source(level: level, byKey: false)
            XCTAssertEqual(try BrightnessMessage(decoding: message.encoded()), message)
        }
    }

    /// A later version may add fields.
    func testUnknownKeysAreIgnored() throws {
        XCTAssertEqual(try BrightnessMessage(decoding: Data(#"{"kind":"noSource","later":[1]}"#.utf8)), .noSource)
    }

    func testBadMessagesThrow() {
        let bad = [
            #"{"byKey":false,"kind":"source","level":1.5}"#,
            #"{"byKey":false,"kind":"source","level":-0.1}"#,
            #"{"byKey":false,"kind":"source","level":1e999}"#,
            #"{"byKey":false,"kind":"source","level":NaN}"#,
            #"{"byKey":false,"kind":"source","level":"0.5"}"#,
            #"{"byKey":false,"kind":"source","level":null}"#,
            #"{"byKey":false,"kind":"source"}"#,
            #"{"kind":"source","level":0.5}"#,
            #"{"byKey":1,"kind":"source","level":0.5}"#,
            #"{"count":40,"fine":false,"kind":"step"}"#,
            #"{"count":0,"fine":false,"kind":"step"}"#,
            #"{"count":0.5,"fine":false,"kind":"step"}"#,
            #"{"count":99999999999999999999,"fine":false,"kind":"step"}"#,
            #"{"fine":false,"kind":"step"}"#,
            #"{"count":1,"kind":"step"}"#,
            #"{"count":1,"fine":false,"kind":"step","level":1.5}"#,
            #"{"count":1,"fine":false,"kind":"step","level":"0.5"}"#,
            #"{"kind":"changed","level":1.5}"#,
            #"{"kind":"changed"}"#,
            #"{"kind":"dim"}"#,
            #"{"automatic":"maybe","following":"none","kind":"state"}"#,
            #"{"automatic":"on","following":"maybe","kind":"state"}"#,
            #"{"following":"none","kind":"state"}"#,
            #"{"automatic":"on","kind":"state"}"#,
            "not JSON", "", "{", "{}", "[]", #""noSource""#, #"{"kind":1}"#,
            #"{"kind":"noSource","x":""# + String(repeating: "a", count: 5000) + #""}"#,
        ]
        for text in bad {
            XCTAssertThrowsError(try BrightnessMessage(decoding: Data(text.utf8)), text) {
                XCTAssertEqual($0 as? WireError, .malformed, text)
            }
        }
    }
}
