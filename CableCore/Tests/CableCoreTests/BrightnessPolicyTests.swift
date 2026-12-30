import CableCore
import XCTest

final class BrightnessPolicyTests: XCTestCase {
    private func policy(automaticIsOn: Bool, after events: BrightnessPolicy.Event...) -> BrightnessPolicy {
        var policy = BrightnessPolicy(automaticIsOn: automaticIsOn)
        for event in events { _ = policy.handle(event) }
        return policy
    }

    /// Following at 0.5, after the app switched automatic brightness off.
    private func followingAfterSwitch() -> BrightnessPolicy {
        policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false), .automatic(isOn: false))
    }

    func testFollowingIsOffByDefault() { XCTAssertFalse(BrightnessDefaults.followMacBook) }

    // MARK: Without following

    /// And automatic brightness is never touched.
    func testKeysWorkWithoutFollowing() {
        var p = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(p.handle(.noSource), [])
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testStepsStayInTheRange() {
        var p = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.98)), [.ease(to: 1, over: 0.1), .show(1)])
        XCTAssertEqual(p.handle(.step(count: -1, fine: false, current: 0.0625)), [.ease(to: 0.0625, over: 0.1), .show(0.0625)])
    }

    /// The user can set a lower level on the iMac itself. Lendlight never sets one below one step, so "down" gets brighter here.
    func testKeyDownBelowOneStepGoesUpToOneStep() {
        let commands: [BrightnessPolicy.Command] = [.ease(to: 0.0625, over: 0.1), .show(0.0625)]
        var idle = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(idle.handle(.step(count: -1, fine: false, current: 0.02)), commands)
        var following = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .changedOnIMac(level: 0.02))
        XCTAssertEqual(following.handle(.step(count: -1, fine: false, current: 0.02)), commands)
    }

    func testFineStepIsAQuarter() {
        var idle = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(idle.handle(.step(count: -1, fine: true, current: 0.5)), [.ease(to: 0.484375, over: 0.1), .show(0.484375)])
        var following = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(following.handle(.step(count: 1, fine: true, current: 0.5)), [.ease(to: 0.515625, over: 0.1), .show(0.515625)])
    }

    /// Following a light sensor leaves levels in between. The indicator would show part of a segment.
    func testANormalStepEndsOnAFullStep() {
        for (count, current, level) in [(1, 0.4, 0.4375), (-1, 0.4, 0.375), (2, 0.4, 0.5), (1, 0.4375, 0.5), (-1, 0.4375, 0.375),
                                        // Almost on a full step already, so a press must still be seen.
                                        (1, 0.43, 0.5), (-1, 0.445, 0.375)] {
            var idle = BrightnessPolicy(automaticIsOn: true)
            XCTAssertEqual(idle.handle(.step(count: count, fine: false, current: current)), [.ease(to: level, over: 0.1), .show(level)])
        }
        var following = policy(automaticIsOn: false, after: .source(level: 0.4, byKey: false))
        XCTAssertEqual(following.handle(.step(count: 1, fine: false, current: 0.4)), [.ease(to: 0.4375, over: 0.1), .show(0.4375)])
    }

    func testNothingIsSavedOrForgottenWithoutFollowing() {
        var p = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(p.handle(.changedOnIMac(level: 0.7)), [])
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [])
        XCTAssertEqual(p.handle(.automatic(isOn: true)), [])
        XCTAssertEqual(p.handle(.switchFailed), [])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    // MARK: Starting

    func testFollowingStartsWithTheMacBooksLevel() {
        var p = BrightnessPolicy(automaticIsOn: false)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .ease(to: 0.5, over: 1)])
        XCTAssertEqual(p.following, .following)
    }

    func testFollowingSwitchesAutomaticOffFirst() {
        var p = BrightnessPolicy(automaticIsOn: true)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
        XCTAssertEqual(p.handle(.source(level: 0.6, byKey: false)), [])
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [.ease(to: 0.6, over: 1)])
        XCTAssertEqual(p.handle(.disconnected), [.restore])
    }

    func testNotFollowingBeforeTheSwitchIsConfirmed() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.automatic(isOn: true)), [], "still on, so nobody turned it on")
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [.ease(to: 0.5, over: 1)])
        XCTAssertEqual(p.following, .following)
    }

    /// The earlier state must stay saved, or automatic brightness would stay off for good.
    func testKeyWhileSwitchingForgetsNothing() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.25)), [.ease(to: 0.3125, over: 0.1), .show(0.3125)])
        XCTAssertEqual(p.handle(.changedOnIMac(level: 0.75)), [])
        XCTAssertEqual(p.handle(.disconnected), [.restore])
    }

    func testNoSourceWhileSwitchingGivesAutomaticBack() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.noSource), [.setAutomatic(true), .forget])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testFailedSwitchAsksAndThenStartsByHand() {
        var p = BrightnessPolicy(automaticIsOn: true)
        _ = p.handle(.source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.switchFailed), [.forget, .askUser])
        XCTAssertEqual(p.following, .failed)
        XCTAssertEqual(p.handle(.source(level: 0.4, byKey: false)), [])
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [.save, .ease(to: 0.4, over: 1)])
        XCTAssertEqual(p.following, .following)
        XCTAssertEqual(p.handle(.noSource), [], "the user turned it off, so it stays off")
    }

    func testKeysWorkAfterAFailedSwitch() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false), .switchFailed)
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.25)), [.ease(to: 0.3125, over: 0.1), .show(0.3125)])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testFollowAgainTriesAFailedSwitchAgain() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false), .switchFailed)
        XCTAssertEqual(p.handle(.noSource), [])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
    }

    // MARK: Pausing

    func testTurnedOnByHandPausesAndIsNotFought() {
        var p = followingAfterSwitch()
        XCTAssertEqual(p.handle(.automatic(isOn: true)), [.forget])
        XCTAssertEqual(p.following, .paused)
        XCTAssertEqual(p.handle(.source(level: 0.4, byKey: false)), [])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testNoSourceThenSourceResumesAfterPause() {
        var p = followingAfterSwitch()
        _ = p.handle(.automatic(isOn: true))
        XCTAssertEqual(p.handle(.noSource), [])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
    }

    /// The app may not turn it off again by itself, but here the user did.
    func testTurnedOffByHandResumesAfterPause() {
        var p = followingAfterSwitch()
        _ = p.handle(.automatic(isOn: true))
        _ = p.handle(.source(level: 0.4, byKey: false))
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [.save, .ease(to: 0.4, over: 1)])
        XCTAssertEqual(p.following, .following)
    }

    func testAutomaticTurnedOffByHandStaysOff() {
        var p = followingAfterSwitch()
        _ = p.handle(.automatic(isOn: true))
        _ = p.handle(.automatic(isOn: false))
        var disconnected = p
        XCTAssertEqual(disconnected.handle(.disconnected), [.restore], "what was saved says off")
        XCTAssertEqual(disconnected.handle(.source(level: 0.5, byKey: false)), [.save, .ease(to: 0.5, over: 1)])
        XCTAssertEqual(p.handle(.noSource), [])
        XCTAssertEqual(p.handle(.disconnected), [.restore])
    }

    func testTurnedOffByHandWithoutASourceStartsNothing() {
        var p = followingAfterSwitch()
        _ = p.handle(.automatic(isOn: true))
        _ = p.handle(.noSource)
        XCTAssertEqual(p.handle(.automatic(isOn: false)), [])
        XCTAssertEqual(p.following, .none)
    }

    // MARK: Adjusting

    /// The Mac moves its own screen by the same step, so there is no difference to keep.
    func testAKeyLeavesNoDifferenceBetweenTheScreens() {
        var p = BrightnessPolicy(automaticIsOn: false)
        _ = p.handle(.source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
        XCTAssertEqual(p.handle(.source(level: 0.25, byKey: false)), [.ease(to: 0.25, over: 1)])
    }

    /// The Mac works out its own new level with this. A dark MacBook starts where the iMac is.
    func testTheMacStepsLikeTheIMac() {
        XCTAssertEqual(BrightnessPolicy.stepped(by: 1, isFine: false, from: 0.4), 0.4375)
        XCTAssertEqual(BrightnessPolicy.stepped(by: -1, isFine: true, from: 0.5), 0.484375)
        XCTAssertEqual(BrightnessPolicy.stepped(by: 1, isFine: false, from: BrightnessPolicy.inRange(0)), 0.125)
        XCTAssertEqual(BrightnessPolicy.stepped(by: 1, isFine: false, from: 1), 1)
        var p = policy(automaticIsOn: false, after: .source(level: 0, byKey: false))
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.0625)), [.ease(to: 0.125, over: 0.1), .show(0.125)])
    }

    /// The Mac's step is another distance on the iMac, and at the lowest levels none at all.
    func testAStepEndsWhereTheMacSaysWhileFollowing() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.328, byKey: false))
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.328, level: 0.385)), [.ease(to: 0.385, over: 0.1), .show(0.385)])
        XCTAssertEqual(p.handle(.step(count: -1, fine: false, current: 0.385, level: 0.01)), [.ease(to: 0.0625, over: 0.1), .show(0.0625)])
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.0625)), [.ease(to: 0.125, over: 0.1), .show(0.125)])
    }

    func testAStepsLevelCountsOnlyWhileFollowing() {
        var p = BrightnessPolicy(automaticIsOn: false)
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5, level: 0.1)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
    }

    /// During an ease, the present level is behind.
    func testStepWhileFollowingStartsFromTheTarget() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.2)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
    }

    func testKeyDownWorksAtOnceAfterManyKeyUps() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.9, byKey: false))
        for _ in 1 ... 5 { _ = p.handle(.step(count: 1, fine: false, current: 1)) }
        XCTAssertEqual(p.handle(.step(count: -1, fine: false, current: 1)), [.ease(to: 0.9375, over: 0.1), .show(0.9375)])
    }

    func testKeyOnTheMacBookMovesTheIMacToo() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .step(count: 1, fine: false, current: 0.5))
        XCTAssertEqual(p.handle(.source(level: 0.75, byKey: true)), [.ease(to: 0.75, over: 0.1)])
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.ease(to: 0.5, over: 1)])
    }

    func testMacBookKeyCanStartFollowing() {
        var p = BrightnessPolicy(automaticIsOn: false)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: true)), [.save, .ease(to: 0.5, over: 1)])
    }

    func testNeverBelowOneStep() {
        var p = BrightnessPolicy(automaticIsOn: false)
        XCTAssertEqual(p.handle(.source(level: 0, byKey: false)), [.save, .ease(to: 0.0625, over: 1)])
    }

    func testAChangeOnTheIMacIsToldToTheMac() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.changedOnIMac(level: 0.75)), [.tell(0.75)])
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.75)), [.ease(to: 0.8125, over: 0.1), .show(0.8125)])
        XCTAssertEqual(p.handle(.source(level: 0.25, byKey: false)), [.ease(to: 0.25, over: 1)])
    }

    // MARK: Ending

    func testClosedLidGivesAutomaticBack() {
        var p = followingAfterSwitch()
        XCTAssertEqual(p.handle(.noSource), [.setAutomatic(true), .forget])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
    }

    func testClosedLidKeepsTheLevel() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.noSource), [])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.disconnected), [.restore])
    }

    func testOpenedLidFollowsAgain() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .noSource)
        XCTAssertEqual(p.handle(.source(level: 0.25, byKey: false)), [.ease(to: 0.25, over: 1)], "no second save")
    }

    func testCablePulledWhileSwitchingRestores() {
        var p = policy(automaticIsOn: true, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.disconnected), [.restore])
    }

    func testDisconnectRestoresOnce() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false))
        XCTAssertEqual(p.handle(.disconnected), [.restore])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    /// The restore turned automatic brightness on again.
    func testFollowingAfterARestoreSwitchesAgain() {
        var p = followingAfterSwitch()
        XCTAssertEqual(p.handle(.disconnected), [.restore])
        XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
    }

    func testLevelChosenAfterFollowingStays() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .noSource)
        XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5)), [.forget, .ease(to: 0.5625, over: 0.1), .show(0.5625)])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testLevelChosenOnTheIMacAfterFollowingStays() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .noSource)
        XCTAssertEqual(p.handle(.changedOnIMac(level: 0.75)), [.forget])
        XCTAssertEqual(p.handle(.disconnected), [])
    }

    func testAutomaticTurnedOnAfterFollowingStays() {
        var p = policy(automaticIsOn: false, after: .source(level: 0.5, byKey: false), .noSource)
        XCTAssertEqual(p.handle(.automatic(isOn: true)), [.forget])
        XCTAssertEqual(p.following, .none)
        XCTAssertEqual(p.handle(.disconnected), [])
    }
}
