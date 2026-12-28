import CableCore
import XCTest

final class FollowSituationTests: XCTestCase {
    func testLines() {
        let all: [(FollowSituation, String?, String?)] = [
            (.off, nil, nil),
            (.following, nil, nil),
            (.noScreen, "This Mac has no built-in screen to follow.", nil),
            (.unavailable, "Not available on this version of macOS.", nil),
            (.outdated, "Update Lendlight Display on the iMac to use this.", nil),
            (.unreadable, "Lendlight can't check the iMac's automatic brightness. Make sure it's off there.", "Show How…"),
            (.lidClosed, "Continues when the lid is open.", nil),
            (.failed, "Turn off automatic brightness on the iMac first.", "Show How…"),
            (.paused, "Paused, because the iMac's automatic brightness was turned on.", "Follow Again"),
            (.mayTurnOnAgain, "You can turn the iMac's automatic brightness on again.", nil),
        ]
        for (situation, line, button) in all {
            XCTAssertEqual(situation.line, line)
            XCTAssertEqual(situation.button, button)
            XCTAssertEqual(situation.isEnabled, ![.noScreen, .unavailable, .outdated].contains(situation))
            XCTAssertEqual(situation.isProblem, situation == .failed || situation == .paused)
        }
    }

    private func situation(isOn: Bool = true, hasScreen: Bool = true, isAvailable: Bool = true, isOutdated: Bool = false, isLidClosed: Bool = false,
                           _ automatic: BrightnessMessage.Automatic? = nil, _ following: BrightnessMessage.Following = .none,
                           mayTurnOnAgain: Bool = false) -> FollowSituation {
        FollowSituation(isOn: isOn, hasScreen: hasScreen, isAvailable: isAvailable, isOutdated: isOutdated, isLidClosed: isLidClosed,
                        automatic: automatic, following: following, mayTurnOnAgain: mayTurnOnAgain)
    }

    func testWhichOneApplies() {
        XCTAssertEqual(situation(isOn: false), .off)
        XCTAssertEqual(situation(isOn: false, .on), .off)
        XCTAssertEqual(situation(isOn: false, .off, mayTurnOnAgain: true), .mayTurnOnAgain)
        XCTAssertEqual(situation(), .following)
        XCTAssertEqual(situation(.on), .following)
        XCTAssertEqual(situation(.off, .following), .following)
        XCTAssertEqual(situation(.unknown, .following), .unreadable)
        XCTAssertEqual(situation(.on, .failed), .failed)
        XCTAssertEqual(situation(.on, .paused), .paused)
    }

    func testThisMacCountsBeforeTheIMac() {
        for isOn in [false, true] {
            XCTAssertEqual(situation(isOn: isOn, hasScreen: false, .on, .failed), .noScreen)
            XCTAssertEqual(situation(isOn: isOn, isAvailable: false, .on, .failed), .unavailable)
        }
        XCTAssertEqual(situation(hasScreen: false, isAvailable: false), .noScreen)
        XCTAssertEqual(situation(hasScreen: false, isOutdated: true), .noScreen)
        XCTAssertEqual(situation(isOutdated: true, isLidClosed: true), .outdated)
        XCTAssertEqual(situation(isOn: false, isOutdated: true), .outdated)
        XCTAssertEqual(situation(isLidClosed: true, .on, .failed), .lidClosed)
        XCTAssertEqual(situation(isOn: false, isLidClosed: true), .off)
    }
}
