import CableCore
import XCTest

final class SharingSituationTests: XCTestCase {
    private func situation(isOn: Bool = true, isAllowed: Bool = true, isOutdated: Bool = false, answer: InputReadiness? = nil,
                           start: SharingSituation.Start = .possible, hasEdge: Bool = true,
                           hasShortcut: Bool = true) -> SharingSituation {
        SharingSituation(isOn: isOn, isAllowed: isAllowed, isOutdated: isOutdated, answer: answer, start: start, edge: .right,
                         hasEdge: hasEdge, hasShortcut: hasShortcut)
    }

    func testSharingLines() {
        XCTAssertNil(SharingSituation.off.line)
        XCTAssertEqual(SharingSituation.needsAccessibility.line, "Needs Accessibility, below.")
        XCTAssertEqual(SharingSituation.displayOn.line, "Works while the display is disconnected.")
        XCTAssertEqual(SharingSituation.ready(.right).line,
                       "Push the pointer through the right edge, or press Control-Option-Command-K.")
        XCTAssertEqual(SharingSituation.asking.line, "Click Allow on the iMac.")
        XCTAssertEqual(SharingSituation.refused.line, "Turned off on the iMac. Turn it on there in Lendlight Display.")
        XCTAssertEqual(SharingSituation.noPermissionOnIMac.line, "On the iMac, allow Lendlight Display under Accessibility.")
        XCTAssertEqual(SharingSituation.outdated.line, "Update Lendlight Display on the iMac to use this.")
        XCTAssertEqual(SharingSituation.failed.line, "Sharing couldn't start. Turn it off and on again.")
        XCTAssertEqual(SharingSituation.readyByEdge(.left).line, "Push the pointer through the left edge.")
    }

    func testEverySideHasAName() {
        let sides = [ScreenEdge.left, .right, .top, .bottom].map { SharingSituation.ready($0).line! }
        for (side, line) in zip(["left", "right", "top", "bottom"], sides) { XCTAssertTrue(line.contains("the \(side) edge")) }
    }

    func testTheAnswerDecides() {
        XCTAssertEqual(situation(), .displayOn)
        XCTAssertEqual(situation(answer: .ready), .ready(.right))
        XCTAssertEqual(situation(answer: .asking), .asking)
        XCTAssertEqual(situation(answer: .refused), .refused)
        XCTAssertEqual(situation(answer: .stopped), .refused)
        XCTAssertEqual(situation(answer: .noPermission), .noPermissionOnIMac)
        XCTAssertEqual(situation(isOutdated: true), .outdated)
    }

    /// No guard process, for example. The menu must not offer what can't begin.
    func testReadyOnlyWhenControlCanBegin() {
        XCTAssertEqual(situation(answer: .ready, start: .failed), .failed)
        XCTAssertFalse(SharingSituation.failed.isReady)
        XCTAssertEqual(situation(answer: .ready, start: .unknown), .displayOn, "for a moment after the iMac's answer")
        XCTAssertEqual(situation(answer: .refused, start: .failed), .refused)
        XCTAssertEqual(situation(start: .failed), .displayOn)
    }

    /// Another app has it.
    func testNoLineNamesAShortcutThatMacOSRefused() {
        let edgeOnly = situation(answer: .ready, hasShortcut: false)
        XCTAssertEqual(edgeOnly, .readyByEdge(.right))
        XCTAssertTrue(edgeOnly.isReady)
    }

    func testNoLineNamesAnEdgeThatNobodyWatches() {
        let shortcutOnly = situation(answer: .ready, hasEdge: false), menuOnly = situation(answer: .ready, hasEdge: false, hasShortcut: false)
        XCTAssertEqual(shortcutOnly.line, "Press Control-Option-Command-K, or choose Control iMac in the menu.")
        XCTAssertEqual(menuOnly.line, "Choose Control iMac in the menu.")
        for situation in [shortcutOnly, menuOnly] {
            XCTAssertTrue(situation.isReady, "the menu offers it")
            XCTAssertFalse(situation.isProblem)
        }
        XCTAssertEqual(situation(answer: .asking, hasEdge: false), .asking)
    }

    func testThisMacComesFirst() {
        for answer in [nil, .ready, .asking, .refused, .noPermission] as [InputReadiness?] {
            XCTAssertEqual(situation(isAllowed: false, answer: answer), .needsAccessibility)
            XCTAssertEqual(situation(isOn: false, isAllowed: false, isOutdated: true, answer: answer), .off)
        }
    }

    func testProblems() {
        let all: [SharingSituation] = [.off, .needsAccessibility, .displayOn, .ready(.left), .asking, .refused, .noPermissionOnIMac, .outdated,
                                       .failed, .readyByEdge(.left)]
        XCTAssertEqual(all.filter(\.isProblem), [.needsAccessibility, .noPermissionOnIMac, .failed])
    }
}
