import CableCore
import XCTest

final class CaptureReportTests: XCTestCase {
    func testTexts() {
        XCTAssertEqual([CaptureReport.cannotBegin, .noTap, .noEdgeTap, .began, .ended(.init(.shortcut)), .guardGone].map(\.text), [
            "control of the iMac can't begin now", "macOS refused to let Lendlight catch the keyboard and trackpad",
            "macOS refused to let Lendlight watch the pointer at the edge of the screen",
            "controlling the iMac", "control of the iMac ended: shortcut", "the guard for the pointer is gone",
        ])
    }

    /// The place is where the user's pointer was.
    func testAnEndCarriesNoValueOfTheInput() {
        let texts = [0.1234, 0.9].map { CaptureReport.ended(.init(.pushedBack(position: $0))).text }
        XCTAssertEqual(texts, Array(repeating: "control of the iMac ended: pushedBack", count: 2))
    }

    func testEveryEndHasATextOfItsOwn() {
        let ends: [InputControl.End] = [.shortcut, .pushedBack(position: 0), .stoppedByIMac, .silence, .connection, .screenOff, .tapStopped,
                                        .noPermission, .timeLimit, .noGuard, .app]
        XCTAssertEqual(Set(ends.map { CaptureReport.ended(.init($0)).text }).count, ends.count)
        for end in ends { XCTAssertTrue("\(end)".hasPrefix(CaptureReport.Cause(end).rawValue), "as before") }
    }
}
