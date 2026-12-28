import CableCore
import XCTest

final class MacProblemTests: XCTestCase {
    func testFirstProblem() {
        XCTAssertEqual(MacProblem.first(of: [.followPaused, .screenRecording]), .screenRecording)
        XCTAssertNil(MacProblem.first(of: []))
        var present = Set(MacProblem.allCases), order: [MacProblem] = []
        while let first = MacProblem.first(of: present) {
            order.append(first)
            present.remove(first)
        }
        XCTAssertEqual(order, [.screenRecording, .localNetwork, .sharingHere, .sharingOnIMac, .followFailed, .followPaused])
    }

    func testMenuTitles() {
        XCTAssertEqual(MacProblem.allCases.map(\.menuTitle), [
            "Allow Screen Recording…", "Allow Local Network…", "Allow Accessibility for sharing…",
            "Allow Accessibility on the iMac…", "Turn off automatic brightness on the iMac…", "Following is paused…",
        ])
    }
}
