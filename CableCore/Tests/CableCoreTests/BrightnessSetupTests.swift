import CableCore
import XCTest

final class BrightnessSetupTests: XCTestCase {
    // MARK: When the sheet opens

    func testSheetOpensOnlyAfterTheSwitch() {
        var rule = SetupSheetRule(knownUnreadable: false)
        XCTAssertEqual(rule.received(automatic: .on, following: .failed), .stay)
        rule.switchedOn()
        XCTAssertEqual(rule.received(automatic: .on, following: .failed), .open)
        XCTAssertEqual(rule.received(automatic: .on, following: .failed), .stay)
        XCTAssertEqual(rule.received(automatic: .off, following: .following), .close)
    }

    func testLaterFailureStaysQuiet() {
        var rule = SetupSheetRule(knownUnreadable: false)
        rule.switchedOn()
        XCTAssertNotEqual(rule.received(automatic: .on, following: .none), .open)
        XCTAssertNotEqual(rule.received(automatic: .off, following: .following), .open)
        XCTAssertNotEqual(rule.received(automatic: .on, following: .failed), .open)
    }

    func testUnreadableOpensOnce() {
        var rule = SetupSheetRule(knownUnreadable: false)
        rule.switchedOn()
        XCTAssertEqual(rule.received(automatic: .unknown, following: .following), .open)
        XCTAssertEqual(rule.received(automatic: .unknown, following: .following), .stay)
        rule = SetupSheetRule(knownUnreadable: true)
        rule.switchedOn()
        XCTAssertEqual(rule.received(automatic: .unknown, following: .following), .stay)
    }

    // MARK: The sheet

    private func failed() -> BrightnessSetup {
        var setup = BrightnessSetup()
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.received(automatic: .on, following: .none)
        XCTAssertEqual(setup.switched(isOn: true), [])
        XCTAssertNil(setup.sheet)
        _ = setup.received(automatic: .on, following: .failed)
        XCTAssertEqual(setup.sheet, .init(isUnreadable: false, isShowingSettings: false))
        return setup
    }

    func testThePictureHidesAndComesBack() {
        var setup = failed()
        XCTAssertEqual(setup.toggleSettings(), [.showSettings])
        XCTAssertEqual(setup.sheet?.isShowingSettings, true)
        XCTAssertEqual(setup.toggleSettings(), [.hideSettings])
        XCTAssertEqual(setup.sheet?.isShowingSettings, false)
        _ = setup.toggleSettings()
        // "Back" was clicked on the iMac.
        setup.iMacShowsPicture()
        XCTAssertEqual(setup.sheet, .init(isUnreadable: false, isShowingSettings: false))
        XCTAssertEqual(setup.toggleSettings(), [.showSettings])
    }

    /// Nobody may be left without the picture and without the button that brings it back.
    func testThePictureComesBackWhenTheSheetGoes() {
        for end in [{ $0.dismiss() }, { $0.switched(isOn: false) }, { $0.windowClosed() }] as [(inout BrightnessSetup) -> [BrightnessMessage]] {
            var setup = failed()
            _ = setup.toggleSettings()
            XCTAssertEqual(end(&setup), [.hideSettings])
            XCTAssertNil(setup.sheet)
            setup = failed()
            XCTAssertEqual(end(&setup), [])
            XCTAssertNil(setup.sheet)
        }
    }

    /// The iMac may get `showSettings` only after it reported that, and then nothing else would bring the picture back.
    func testSheetClosesWhenTheSettingIsOff() {
        var setup = failed()
        XCTAssertEqual(setup.received(automatic: .off, following: .following), [])
        setup = failed()
        _ = setup.toggleSettings()
        XCTAssertEqual(setup.received(automatic: .off, following: .following), [.hideSettings])
        XCTAssertNil(setup.sheet)
        XCTAssertEqual(setup.windowClosed(), [])
    }

    func testShowHowOpensItAtAnyTime() {
        var setup = BrightnessSetup()
        setup.showHow()
        XCTAssertNil(setup.sheet, "nothing to show without an iMac")
        setup.connected(knownUnreadable: true, isPaused: false)
        _ = setup.received(automatic: .unknown, following: .following)
        XCTAssertNil(setup.sheet)
        setup.showHow()
        XCTAssertEqual(setup.sheet, .init(isUnreadable: true, isShowingSettings: false))
    }

    func testDoneIsRemembered() {
        var setup = BrightnessSetup()
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.received(automatic: .unknown, following: .none)
        _ = setup.switched(isOn: true)
        _ = setup.received(automatic: .unknown, following: .following)
        XCTAssertNotNil(setup.sheet)
        _ = setup.dismiss()
        XCTAssertTrue(setup.knownUnreadable)
        _ = setup.switched(isOn: false)
        _ = setup.switched(isOn: true)
        _ = setup.received(automatic: .unknown, following: .following)
        XCTAssertNil(setup.sheet)
    }

    func testNotNowIsNotRemembered() {
        var setup = failed()
        _ = setup.dismiss()
        XCTAssertFalse(setup.knownUnreadable)
    }

    /// The switch was turned on long before, or the window is closed meanwhile.
    func testNothingOpensLater() {
        var setup = BrightnessSetup()
        _ = setup.switched(isOn: true)
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.received(automatic: .on, following: .failed)
        XCTAssertNil(setup.sheet)

        setup = BrightnessSetup()
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.switched(isOn: true)
        _ = setup.windowClosed()
        _ = setup.received(automatic: .on, following: .failed)
        XCTAssertNil(setup.sheet)
    }

    func testSheetClosesWithTheConnection() {
        var setup = failed()
        _ = setup.toggleSettings()
        setup.disconnected()
        XCTAssertNil(setup.sheet)
        XCTAssertNil(setup.automatic)
        XCTAssertEqual(setup.following, .none)
    }

    func testSheetClosesWithThePicture() {
        var setup = failed()
        _ = setup.toggleSettings()
        setup.pictureEnded()
        XCTAssertNil(setup.sheet)
        XCTAssertEqual(setup.windowClosed(), [])
    }

    // MARK: Turning it on again

    func testMayTurnOnAgainOnlyAfterTurningItOffByHand() {
        var setup = failed()
        _ = setup.received(automatic: .off, following: .following)
        XCTAssertFalse(setup.mayTurnOnAgain)
        _ = setup.switched(isOn: false)
        XCTAssertTrue(setup.mayTurnOnAgain)
        _ = setup.windowClosed()
        XCTAssertFalse(setup.mayTurnOnAgain)

        // Switched off by the app, which also turns it on again.
        setup = BrightnessSetup()
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.received(automatic: .on, following: .none)
        _ = setup.switched(isOn: true)
        _ = setup.received(automatic: .off, following: .following)
        _ = setup.switched(isOn: false)
        XCTAssertFalse(setup.mayTurnOnAgain)
    }

    func testMayTurnOnAgainEndsWhenItIsOn() {
        var setup = failed()
        _ = setup.received(automatic: .off, following: .following)
        _ = setup.switched(isOn: false)
        _ = setup.received(automatic: .off, following: .none)
        XCTAssertTrue(setup.mayTurnOnAgain)
        _ = setup.received(automatic: .on, following: .none)
        XCTAssertFalse(setup.mayTurnOnAgain)
    }

    // MARK: The pause

    private func paused() -> BrightnessSetup {
        var setup = BrightnessSetup()
        setup.connected(knownUnreadable: false, isPaused: false)
        _ = setup.received(automatic: .off, following: .following)
        XCTAssertFalse(setup.isPaused)
        _ = setup.received(automatic: .on, following: .paused)
        XCTAssertTrue(setup.isPaused)
        return setup
    }

    /// The iMac forgets it as soon as there is no level to follow, with a closed lid for example.
    func testOnlyTheUserEndsAPause() {
        var setup = paused()
        for automatic in [BrightnessMessage.Automatic.on, .unknown] {
            _ = setup.received(automatic: automatic, following: .none)
            XCTAssertTrue(setup.isPaused)
        }
        setup.pictureEnded()
        XCTAssertTrue(setup.isPaused, "the display is off")
        setup.followAgain()
        XCTAssertFalse(setup.isPaused)

        setup = paused()
        _ = setup.received(automatic: .off, following: .none)
        XCTAssertFalse(setup.isPaused)

        setup = paused()
        _ = setup.switched(isOn: false)
        _ = setup.switched(isOn: true)
        XCTAssertFalse(setup.isPaused)
    }

    /// The iMac says so while it can't set a level yet, and follows by itself after that.
    func testAPauseIsOverOnceTheSettingIsOff() {
        var setup = paused()
        _ = setup.received(automatic: .off, following: .paused)
        XCTAssertFalse(setup.isPaused)
        XCTAssertEqual(setup.following, .none)
    }

    func testAPauseComesBackWithItsIMac() {
        var setup = paused()
        setup.disconnected()
        XCTAssertFalse(setup.isPaused, "it belongs to that iMac")
        setup.connected(knownUnreadable: false, isPaused: true)
        XCTAssertTrue(setup.isPaused)
        _ = setup.received(automatic: .on, following: .none)
        XCTAssertTrue(setup.isPaused)
    }

    /// The last news of the pause was still on its way.
    func testSwitchingOnEndsAPauseThatCameLate() {
        var setup = paused()
        _ = setup.switched(isOn: false)
        _ = setup.received(automatic: .on, following: .paused)
        _ = setup.switched(isOn: true)
        XCTAssertFalse(setup.isPaused)
    }

    func testMayTurnOnAgainAfterAPauseThatEndedByHand() {
        var setup = paused()
        _ = setup.received(automatic: .on, following: .none)
        _ = setup.received(automatic: .off, following: .none)
        _ = setup.received(automatic: .off, following: .following)
        _ = setup.switched(isOn: false)
        XCTAssertTrue(setup.mayTurnOnAgain)

        // The app turned it off, after "Follow Again".
        setup = paused()
        setup.followAgain()
        _ = setup.received(automatic: .on, following: .none)
        _ = setup.received(automatic: .off, following: .following)
        _ = setup.switched(isOn: false)
        XCTAssertFalse(setup.mayTurnOnAgain)
    }
}
