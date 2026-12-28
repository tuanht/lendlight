import CableCore
import XCTest

final class ModeMessageTests: XCTestCase {
    func testModeMessagesRoundTrip() throws {
        let messages: [(ModeMessage, String)] = [
            (.display, "display"), (.idle, "idle"), (.showDisplay, "showDisplay"), (.hideDisplay, "hideDisplay"),
            (.input, "input"),
        ]
        for (message, kind) in messages {
            XCTAssertEqual(String(decoding: message.encoded(), as: UTF8.self), #"{"kind":"\#(kind)"}"#)
            XCTAssertEqual(try ModeMessage(decoding: message.encoded()), message)
        }
    }

    func testStatesRoundTrip() throws {
        for readiness in [InputReadiness.ready, .asking, .refused, .stopped, .noPermission] {
            let message = ModeMessage.state(readiness)
            XCTAssertEqual(String(decoding: message.encoded(), as: UTF8.self), #"{"input":"\#(readiness.rawValue)","kind":"state"}"#)
            XCTAssertEqual(try ModeMessage(decoding: message.encoded()), message)
        }
    }

    /// A later version may add fields.
    func testUnknownKeysAreIgnored() throws {
        XCTAssertEqual(try ModeMessage(decoding: Data(#"{"side":"left","kind":"idle"}"#.utf8)), .idle)
    }

    func testBadMessagesAreMalformed() {
        let long = #"{"kind":"idle","x":""# + String(repeating: "a", count: 5000) + #""}"#
        for text in [#"{"kind":"sleep"}"#, #"{"kind":""}"#, #"{"kind":1}"#, #"{"kind":"state"}"#,
                     #"{"kind":"state","input":"maybe"}"#, "{}", "[]", #""idle""#, "", "{", long] {
            XCTAssertThrowsError(try ModeMessage(decoding: Data(text.utf8)), text) {
                XCTAssertEqual($0 as? WireError, .malformed, text)
            }
        }
    }
}
