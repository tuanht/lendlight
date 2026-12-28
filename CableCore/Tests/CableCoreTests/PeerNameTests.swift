import CableCore
import XCTest

final class PeerNameTests: XCTestCase {
    func testNameIsMadeSafe() {
        XCTAssertEqual(PeerName.shown("MacBook\nPro\u{202E}"), "MacBook Pro")
        XCTAssertEqual(PeerName.shown(String(repeating: "a", count: 500)).count, 40)
        XCTAssertEqual(PeerName.shown(" \n "), "Unknown Mac")
    }

    func testEveryKindOfLineBreakIsOneSpace() {
        for lineBreak in ["\r", "\r\n", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"] {
            XCTAssertEqual(PeerName.shown("a\(lineBreak)b"), "a b")
        }
    }

    func testNothingInvisibleIsLeft() {
        XCTAssertEqual(PeerName.shown("\u{0}a\u{7}\t\u{1B}b\u{200B}\u{2066}c\u{FEFF}"), "abc")
        XCTAssertEqual(PeerName.shown("\u{200B}\u{202E}"), "Unknown Mac")
    }

    func testNoSpaceIsLeftAtTheCut() {
        XCTAssertEqual(PeerName.shown(String(repeating: "a", count: 39) + " b"), String(repeating: "a", count: 39))
    }

    /// Thousands of accents on one letter count as one character, but would cover the window.
    func testAccentsCannotPileUp() {
        XCTAssertLessThanOrEqual(PeerName.shown("a" + String(repeating: "\u{301}", count: 1500)).unicodeScalars.count, 160)
    }

    func testOrdinaryNamesStay() {
        XCTAssertEqual(PeerName.shown("Tuấn’s MacBook Pro (2)"), "Tuấn’s MacBook Pro (2)")
    }
}
