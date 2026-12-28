import CableCore
import XCTest

final class ConnectionPolicyTests: XCTestCase {
    private typealias Event = ConnectionPolicy.Event
    private typealias Command = ConnectionPolicy.Command

    private func policy(after events: Event...) -> ConnectionPolicy {
        var policy = ConnectionPolicy()
        for event in events { _ = policy.handle(event) }
        return policy
    }

    private func hasRetry(_ commands: [Command]) -> Bool {
        commands.contains { if case .retry = $0 { true } else { false } }
    }

    private func hasConnect(_ commands: [Command]) -> Bool {
        commands.contains { if case .connect = $0 { true } else { false } }
    }

    // MARK: Waking

    /// The display may have been about to sleep when the capture failed.
    func testWakingTriesAFailedPictureAgain() {
        var p = policy(after: .found(id: "a", trusted: true), .connected, .captureFailed)
        XCTAssertEqual(p.handle(.woke), [.use(.display)])
        XCTAssertEqual(p.handle(.woke), [.none], "only once")
    }

    func testWakingShowsNothingThatIsNotWanted() {
        var paused = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(paused.handle(.woke), [.none])
        var forbidden = policy(after: .found(id: "a", trusted: true), .connected, .mayCapture(false))
        XCTAssertEqual(forbidden.handle(.woke), [.none])
        var shown = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(shown.handle(.woke), [.none])
    }

    // MARK: Connecting

    func testTrustedReceiverConnectsByItself() {
        var p = ConnectionPolicy()
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        XCTAssertFalse(p.mayAsk)
        XCTAssertEqual(p.handle(.connected), [.use(.display)])
    }

    func testUntrustedReceiverWaitsForAClick() {
        var p = ConnectionPolicy()
        XCTAssertEqual(p.handle(.found(id: "a", trusted: false)), [.none])
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.connect(id: "a")])
        XCTAssertTrue(p.mayAsk)
    }

    func testOnlyOneConnectionAtATime() {
        var p = policy(after: .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.none])
        XCTAssertEqual(p.handle(.found(id: "b", trusted: true)), [.none])
        _ = p.handle(.connected)
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.none])
        XCTAssertEqual(p.handle(.found(id: "b", trusted: true)), [.none])
    }

    func testClickingAnotherReceiverMovesThere() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.userConnect(id: "b")), [.disconnect, .removeDisplay(after: 10), .connect(id: "b")])
        // Without the connection to b, nothing else would ever remove the display.
        XCTAssertEqual(p.handle(.connected), [.use(.display)])
    }

    /// Nobody was asked, so the click still counts.
    func testAClickOutlivesAFailedTry() {
        var p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"))
        XCTAssertEqual(p.handle(.failed), [.retry(after: 0.5)])
        XCTAssertEqual(p.handle(.found(id: "a", trusted: false)), [.connect(id: "a")])
        XCTAssertTrue(p.mayAsk)
    }

    /// The cable was pulled while the iMac asked. One click is one question.
    func testAClickEndsWithTheQuestion() {
        var p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"))
        XCTAssertFalse(hasRetry(p.handle(.lost)))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        XCTAssertFalse(p.mayAsk)
    }

    func testAClickCountsForOneConnection() {
        var p = policy(after: .userConnect(id: "a"), .connected, .lost)
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        XCTAssertFalse(p.mayAsk)
    }

    func testRetryDelays() {
        var p = policy(after: .found(id: "a", trusted: true))
        for delay in [0.5, 1, 2, 5, 5] {
            XCTAssertEqual(p.handle(.failed), [.retry(after: delay)])
            XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        }
        _ = p.handle(.connected)
        _ = p.handle(.lasted)
        XCTAssertTrue(p.handle(.lost).contains(.retry(after: 0.5)))
        _ = p.handle(.found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.failed), [.retry(after: 1)])
    }

    /// The iMac allows each connection, and each one ends a moment later.
    func testAConnectionThatEndsAtOnceIsAFailure() {
        var p = policy(after: .found(id: "a", trusted: true))
        for delay in [0.5, 1, 2, 5, 5] {
            _ = p.handle(.connected)
            XCTAssertTrue(p.handle(.lost).contains(.retry(after: delay)), "\(delay)")
            XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        }
        XCTAssertEqual(p.handle(.lasted), [.none], "too late, that connection is over")
        XCTAssertEqual(p.handle(.failed), [.retry(after: 5)])
    }

    /// The cable went in again, the Mac woke, or the user clicked.
    func testAfterAShortConnectionWakingAndAClickStillCount() {
        for event in [Event.woke, .userConnect(id: "a")] {
            var p = policy(after: .found(id: "a", trusted: true), .failed, .failed, .failed, .found(id: "a", trusted: true), .connected)
            _ = p.handle(event)
            XCTAssertTrue(p.handle(.lost).contains(.retry(after: 0.5)), "\(event)")
        }
    }

    func testWakingLooksAgainAtOnce() {
        var p = policy(after: .found(id: "a", trusted: true), .failed, .failed, .failed)
        XCTAssertEqual(p.handle(.woke), [.retry(after: 0)])
        XCTAssertEqual(p.handle(.failed), [.retry(after: 0.5)])
        p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.woke), [.none])
    }

    // MARK: Disconnecting

    func testDisconnectPausesThroughSleepAndCablePull() {
        var p = ConnectionPolicy()
        _ = p.handle(.found(id: "a", trusted: true)); _ = p.handle(.connected)
        _ = p.handle(.userDisconnect)
        XCTAssertEqual(p.handle(.woke), [.none])
        _ = p.handle(.lost)
        XCTAssertFalse(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
        XCTAssertTrue(p.handle(.userConnect(id: "a")).contains(.connect(id: "a")))
        XCTAssertFalse(p.isPaused)
    }

    func testAPauseSurvivesARestart() {
        var p = ConnectionPolicy(isPaused: true)
        XCTAssertTrue(p.isPaused)
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))))
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.connect(id: "a")])
        XCTAssertFalse(p.isPaused)
    }

    func testDisconnectClosesTheConnection() {
        var p = policy(after: .otherScreens(present: true), .connected)
        XCTAssertEqual(p.handle(.userDisconnect), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertTrue(p.isPaused)
    }

    /// "Disconnect display" is also there while the Mac reconnects.
    func testDisconnectWhileReconnecting() {
        var p = policy(after: .found(id: "a", trusted: true), .connected, .lost)
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0)])
        p = policy(after: .found(id: "a", trusted: true), .connected, .lost, .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.userDisconnect), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))))
    }

    func testCancelPausesOnlyApproved() {
        var p = policy(after: .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.cancel), [.disconnect])
        XCTAssertTrue(p.isPaused)

        p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"))
        XCTAssertEqual(p.handle(.cancel), [.disconnect])
        XCTAssertFalse(p.isPaused)
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
    }

    /// The button stays between two tries.
    func testCancelBetweenTwoTries() {
        var p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"), .failed)
        XCTAssertEqual(p.handle(.cancel), [.none])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        p = policy(after: .found(id: "a", trusted: true), .failed)
        XCTAssertEqual(p.handle(.cancel), [.none])
        XCTAssertTrue(p.isPaused)
    }

    /// The iMac may have allowed it just before the click.
    func testCancelJustAfterTheConnection() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.cancel), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertTrue(p.isPaused)
    }

    // MARK: Forgetting

    func testForgettingDisconnectsWithoutAPause() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.userForget(id: "a")), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertFalse(p.isPaused)
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        XCTAssertFalse(hasRetry(p.handle(.woke)))
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.connect(id: "a")])
        XCTAssertTrue(p.mayAsk)
    }

    func testForgettingWhileConnectingOrBetweenTwoTries() {
        var p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"))
        XCTAssertTrue(p.handle(.userForget(id: "a")).contains(.disconnect))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))

        p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"), .failed)
        XCTAssertFalse(p.handle(.userForget(id: "a")).contains(.disconnect))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))

        // The display still waits for its end.
        p = policy(after: .found(id: "a", trusted: true), .connected, .lost)
        XCTAssertEqual(p.handle(.userForget(id: "a")), [.removeDisplay(after: 0)])
    }

    func testForgettingAnotherReceiverChangesNothing() {
        var p = policy(after: .found(id: "b", trusted: true), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.userForget(id: "a")), [.none])
        XCTAssertEqual(p.handle(.userDisconnect), [.disconnect, .removeDisplay(after: 0)])
    }

    /// A paused Mac with no other screen is connected too.
    func testForgettingOnAMini() {
        var p = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.userForget(id: "a")), [.disconnect, .keepDisplay])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
    }

    // MARK: Refusals

    func testDeclinedWaitsForAClick() {
        for reason in [Reason.declined, .version, .badSignature] {
            var p = policy(after: .found(id: "a", trusted: true))
            XCTAssertEqual(p.handle(.refused(reason)), [.none], "\(reason)")
            XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))), "\(reason)")
            XCTAssertFalse(hasRetry(p.handle(.woke)), "\(reason)")
            XCTAssertEqual(p.handle(.found(id: "b", trusted: true)), [.connect(id: "b")], "\(reason)")
            XCTAssertTrue(p.handle(.userConnect(id: "a")).contains(.connect(id: "a")), "\(reason)")
            XCTAssertFalse(p.isPaused, "\(reason)")
        }
    }

    func testUnknownForgetsAndWaits() {
        var p = policy(after: .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.refused(.unknown)), [.forget(id: "a")])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.connect(id: "a")])
        XCTAssertTrue(p.mayAsk)
    }

    func testBusyConnectsWhenFree() {
        var p = policy(after: .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.refused(.busy)), [.none])
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
    }

    func testBusyAfterDisconnectStaysOff() {
        var p = policy(after: .otherScreens(present: true), .found(id: "a", trusted: true), .refused(.busy), .userDisconnect)
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))))
    }

    /// Only an approved Mac connects by itself when the iMac is free.
    func testBusyUsesUpTheClick() {
        var p = policy(after: .found(id: "a", trusted: false), .userConnect(id: "a"), .refused(.busy))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
    }

    // MARK: The virtual display

    func testLostConnectionRemovesDisplayAfterTenSeconds() {
        var p = policy(after: .otherScreens(present: true), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.lost), [.removeDisplay(after: 10), .retry(after: 0.5)])
        // A failed try doesn't start the 10 seconds again.
        _ = p.handle(.found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.failed), [.retry(after: 1)])
    }

    func testLostConnectionKeepsDisplayWhenItIsTheOnlyOne() {
        var p = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.lost), [.keepDisplay, .retry(after: 0.5)])
    }

    func testUnpluggingTheOtherScreenCancelsRemoval() {
        var p = policy(after: .found(id: "a", trusted: true), .connected, .lost)
        XCTAssertEqual(p.handle(.otherScreens(present: false)), [.keepDisplay])
        XCTAssertEqual(p.handle(.otherScreens(present: false)), [.none])
        // And the other way round.
        XCTAssertEqual(p.handle(.otherScreens(present: true)), [.removeDisplay(after: 10)])
    }

    func testScreensDoNotMatterWhileThePictureIsOn() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.otherScreens(present: false)), [.none])
        XCTAssertEqual(p.handle(.otherScreens(present: true)), [.none])
        // Also after a reconnect.
        _ = p.handle(.lost); _ = p.handle(.found(id: "a", trusted: true)); _ = p.handle(.connected)
        XCTAssertEqual(p.handle(.otherScreens(present: false)), [.none])
    }

    // MARK: A Mac with no other screen

    func testMiniStaysReachableAfterDisconnect() {
        var p = ConnectionPolicy()
        _ = p.handle(.otherScreens(present: false))
        _ = p.handle(.found(id: "a", trusted: true)); _ = p.handle(.connected)
        XCTAssertEqual(p.handle(.userDisconnect), [.keepDisplay, .use(.idle)])
        _ = p.handle(.lost)
        XCTAssertTrue(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
        XCTAssertEqual(p.handle(.connected), [.use(.idle)])
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.use(.display)])
    }

    func testPausedMiniDoesNotConnectToAStranger() {
        var p = ConnectionPolicy(isPaused: true)
        _ = p.handle(.otherScreens(present: false))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        XCTAssertTrue(hasConnect(p.handle(.found(id: "b", trusted: true))))
    }

    /// Its windows would stay on a screen that nobody sees, and it can be reached without the iMac now.
    func testPausedMiniWithANewScreenDisconnects() {
        var p = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.otherScreens(present: true)), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))))
    }

    // MARK: Capturing

    func testNoPermissionMeansIdle() {
        var p = policy(after: .mayCapture(false), .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.connected), [.use(.idle)])
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.use(.idle)])
        XCTAssertEqual(p.handle(.mayCapture(true)), [.use(.display)])
        XCTAssertEqual(p.handle(.mayCapture(true)), [.none])
    }

    func testPermissionDoesNotEndAPause() {
        var p = policy(after: .otherScreens(present: false), .mayCapture(false), .found(id: "a", trusted: true),
                       .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.mayCapture(true)), [.none])
    }

    func testPermissionTakenAway() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.mayCapture(false)), [.removeDisplay(after: 0), .use(.idle)])
        p = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.mayCapture(false)), [.keepDisplay, .use(.idle)])
    }

    func testFailedCaptureGoesIdle() {
        var p = policy(after: .otherScreens(present: true), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.captureFailed), [.removeDisplay(after: 0), .use(.idle)])
        // The permission was there all the time, so hearing of it again changes nothing.
        XCTAssertEqual(p.handle(.mayCapture(true)), [.none])
        XCTAssertFalse(p.isPaused)
        XCTAssertEqual(p.handle(.userConnect(id: "a")), [.use(.display)])

        p = policy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.captureFailed), [.keepDisplay, .use(.idle)])
    }

    // MARK: Sharing the keyboard and trackpad

    private func sharingPolicy(after events: Event...) -> ConnectionPolicy {
        var policy = ConnectionPolicy(sharesInput: true)
        for event in events { _ = policy.handle(event) }
        return policy
    }

    func testDisconnectDisplaySwitchesToInput() {
        var p = ConnectionPolicy(sharesInput: true)
        _ = p.handle(.otherScreens(present: true))
        _ = p.handle(.found(id: "a", trusted: true)); XCTAssertTrue(p.handle(.connected).contains(.use(.display)))
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0), .use(.input)])
        _ = p.handle(.lost)
        XCTAssertTrue(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
        XCTAssertEqual(p.handle(.connected), [.use(.input)])
        XCTAssertTrue(p.handle(.userConnect(id: "a")).contains(.use(.display)))
    }

    func testMiniWithoutAScreenKeepsItsDisplay() {
        var p = sharingPolicy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.userDisconnect), [.keepDisplay, .use(.input)])
    }

    func testSharingAfterARestart() {
        var p = ConnectionPolicy(isPaused: true, sharesInput: true)
        XCTAssertEqual(p.handle(.found(id: "b", trusted: false)), [.none])
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        XCTAssertFalse(p.mayAsk)
        XCTAssertEqual(p.handle(.connected), [.use(.input)])
    }

    /// The picture stays off until the user wants it.
    func testNothingButAClickEndsThePauseWhileSharing() {
        for event in [.woke, .mayCapture(false), .mayCapture(true), .captureFailed, .otherScreens(present: false),
                      .otherScreens(present: true), .sharing(isOn: true), .found(id: "a", trusted: true)] as [Event] {
            var p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .userDisconnect)
            let commands = p.handle(event)
            XCTAssertFalse(commands.contains(.use(.display)) || commands.contains(.use(.idle)), "\(event)")
            XCTAssertFalse(commands.contains(.disconnect), "\(event)")
            XCTAssertTrue(p.isPaused, "\(event)")
        }
    }

    /// The input needs no Screen Recording.
    func testInputWithoutThePermissionToCapture() {
        var p = sharingPolicy(after: .mayCapture(false), .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.connected), [.use(.idle)], "the display isn't paused")
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0), .use(.input)])
    }

    func testDisconnectWhileReconnectingGoesOnForInput() {
        var p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .lost)
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0)])
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .lost, .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0)])
        XCTAssertEqual(p.handle(.connected), [.use(.input)])
    }

    /// The click was for the display, so it must not lead to a connection for input.
    func testDisconnectEndsAClickOnAStranger() {
        var p = sharingPolicy(after: .found(id: "a", trusted: false), .userConnect(id: "a"))
        XCTAssertTrue(p.handle(.userDisconnect).contains(.disconnect))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        p = sharingPolicy(after: .found(id: "a", trusted: false), .userConnect(id: "a"), .failed)
        _ = p.handle(.userDisconnect)
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        XCTAssertFalse(p.mayAsk)
    }

    /// Cancel counts as "Disconnect display" for an approved iMac.
    func testCancelLeavesTheInput() {
        var p = sharingPolicy(after: .found(id: "a", trusted: true))
        XCTAssertEqual(p.handle(.cancel), [.disconnect])
        XCTAssertTrue(p.isPaused)
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        XCTAssertEqual(p.handle(.connected), [.use(.input)])
    }

    func testSharingOffWhilePausedDisconnects() {
        var p = sharingPolicy(after: .otherScreens(present: true), .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.sharing(isOn: false)), [.disconnect, .removeDisplay(after: 0)])
        XCTAssertEqual(p.handle(.sharing(isOn: false)), [.none])
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))))
        XCTAssertTrue(p.isPaused)
    }

    func testSharingOffWhilePausedWithoutAnotherScreenGoesIdle() {
        var p = sharingPolicy(after: .otherScreens(present: false), .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.sharing(isOn: false)), [.use(.idle)])
        XCTAssertEqual(p.handle(.sharing(isOn: true)), [.use(.input)])
    }

    func testSharingOffWhileNotConnected() {
        var p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .userDisconnect, .lost)
        XCTAssertEqual(p.handle(.sharing(isOn: false)), [.none])
        XCTAssertFalse(hasRetry(p.handle(.woke)))
        p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .userDisconnect, .lost, .found(id: "a", trusted: true))
        XCTAssertTrue(p.handle(.sharing(isOn: false)).contains(.disconnect))
    }

    func testSharingOnWhilePausedLooksForTheIMac() {
        var p = policy(after: .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertEqual(p.handle(.sharing(isOn: true)), [.retry(after: 0)])
        XCTAssertEqual(p.handle(.found(id: "a", trusted: true)), [.connect(id: "a")])
        XCTAssertEqual(p.handle(.connected), [.use(.input)])
    }

    func testSharingDoesNotMatterWhileThePictureIsOn() {
        var p = policy(after: .found(id: "a", trusted: true), .connected)
        XCTAssertEqual(p.handle(.sharing(isOn: true)), [.none])
        XCTAssertEqual(p.handle(.sharing(isOn: false)), [.none])
        _ = p.handle(.sharing(isOn: true))
        XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0), .use(.input)])
    }

    /// Forgetting and refusing count for the input too.
    func testAForgottenOrRefusedIMacGetsNoInput() {
        var p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .userDisconnect)
        XCTAssertTrue(p.handle(.userForget(id: "a")).contains(.disconnect))
        XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: false))))
        for reason in [Reason.declined, .unknown] {
            p = sharingPolicy(after: .found(id: "a", trusted: true), .connected, .userDisconnect, .lost,
                              .found(id: "a", trusted: true), .refused(reason))
            XCTAssertFalse(hasConnect(p.handle(.found(id: "a", trusted: true))), "\(reason)")
            XCTAssertFalse(hasRetry(p.handle(.sharing(isOn: true))), "\(reason)")
        }
    }
}
