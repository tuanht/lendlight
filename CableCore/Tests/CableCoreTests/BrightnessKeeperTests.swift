import CableCore
import XCTest

/// Notes the order of everything that is done to it.
private final class FakePanel: BrightnessPanel {
    enum Call: Equatable { case note(BrightnessNote), level(Double), automatic(Bool) }

    var level: Double? = 0.5
    var isAutomatic: Bool?
    var isAsleep = false
    /// `setAutomatic` returns false, or returns true and changes nothing.
    var refusesSwitch = false, ignoresSwitch = false
    var refusesLevel = false
    var calls: [Call] = []

    init(isAutomatic: Bool?) { self.isAutomatic = isAutomatic }

    func setLevel(_ level: Double) -> Bool {
        calls.append(.level(level))
        if !refusesLevel { self.level = level }
        return !refusesLevel
    }

    func setAutomatic(_ on: Bool) -> Bool {
        calls.append(.automatic(on))
        if !refusesSwitch, !ignoresSwitch { isAutomatic = on }
        return !refusesSwitch
    }

    var switches: [Bool] { calls.compactMap { if case .automatic(let on) = $0 { on } else { nil } } }
    var setsLevel: Bool { calls.contains { if case .level = $0 { true } else { false } } }
}

final class BrightnessKeeperTests: XCTestCase {
    private var panel = FakePanel(isAutomatic: true)
    private var disk = BrightnessNote()
    private var states: [BrightnessMessage] = []
    private var shown: [Double] = []
    private var now = 100.0

    private func keeper(isAutomatic: Bool?, note: BrightnessNote = .init()) -> BrightnessKeeper {
        panel = FakePanel(isAutomatic: isAutomatic)
        return restarted(with: note)
    }

    /// A new start of the app on the same iMac.
    private func restarted(with note: BrightnessNote) -> BrightnessKeeper {
        disk = note
        panel.calls = []
        states = []
        shown = []
        let keeper = BrightnessKeeper(panel: panel, note: note) { [unowned self] in
            disk = $0
            panel.calls.append(.note($0))
        }
        keeper.onState = { [unowned self] in states.append($0) }
        keeper.onShow = { [unowned self] in shown.append($0) }
        return keeper
    }

    /// As the app's timer does it.
    private func run(_ keeper: BrightnessKeeper, for seconds: Double) {
        let end = now + seconds
        while let next = keeper.nextTime(after: now), next <= end {
            now = max(now, next)
            keeper.tick(at: now)
        }
        now = end
    }

    private func source(_ level: Double) -> BrightnessMessage { .source(level: level, byKey: false) }

    // MARK: Following

    func testNothingHappensWithoutAMac() {
        let keeper = keeper(isAutomatic: true)
        keeper.start(at: now)
        XCTAssertNil(keeper.nextTime(after: now))
        keeper.receive(source(0.8), at: now)
        keeper.giveBackNow()
        XCTAssertEqual(panel.calls, [])
    }

    func testWithoutFollowingNothingIsTouched() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(.noSource, at: now)
        run(keeper, for: 5)
        keeper.end(at: now)
        run(keeper, for: 5)
        keeper.giveBackNow()
        XCTAssertEqual(panel.calls, [])
        XCTAssertEqual(states, [.state(automatic: .on, following: .none)])
    }

    func testSavesOnDiskBeforeAnythingIsChanged() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(panel.calls, [.note(.init(saved: .init(level: 0.5, isAutomatic: true))), .automatic(false)])
        run(keeper, for: 1.1)
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(states.last, .state(automatic: .off, following: .following))
    }

    func testDisconnectBringsBackLevelThenAutomaticThenForgets() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.calls = []
        keeper.end(at: now)
        XCTAssertFalse(keeper.isReady)
        run(keeper, for: 0.4)
        XCTAssertEqual(panel.switches, [])
        XCTAssertNotNil(disk.saved)
        run(keeper, for: 0.2)
        XCTAssertTrue(keeper.isReady)
        XCTAssertEqual(panel.level, 0.5)
        // From here on, only the automatic setting is still owed.
        XCTAssertEqual(panel.calls.suffix(3), [.level(0.5), .note(.init(owesAutomatic: true)), .automatic(true)])
        run(keeper, for: 2)
        XCTAssertEqual(disk, .init())
        XCTAssertNil(keeper.nextTime(after: now))
    }

    func testAutomaticThatWasOffStaysOff() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.switches, [])
        XCTAssertEqual(disk, .init())
    }

    func testUnreadableAutomaticIsNeverSwitched() {
        let keeper = keeper(isAutomatic: nil)
        keeper.begin(offset: 0, at: now)
        XCTAssertEqual(states, [.state(automatic: .unknown, following: .none)])
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.8)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.switches, [])
    }

    func testAnotherMacEndsTheFirst() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.begin(offset: 0, at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .none))
    }

    // MARK: Switching automatic brightness off

    func testSlowSwitchIsReadAgainAfterASecond() {
        let keeper = keeper(isAutomatic: true)
        panel.ignoresSwitch = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 0.5)
        XCTAssertFalse(panel.setsLevel)
        panel.isAutomatic = false
        run(keeper, for: 1.7)
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(panel.switches, [false])
    }

    func testSwitchThatStaysOnFailsAndIsTurnedOnAgain() {
        let keeper = keeper(isAutomatic: true)
        panel.ignoresSwitch = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.switches, [false, true])
        XCTAssertFalse(panel.setsLevel)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .failed))
        XCTAssertEqual(disk, .init())
    }

    func testRefusedSwitchFailsAtOnce() {
        let keeper = keeper(isAutomatic: true)
        panel.refusesSwitch = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .failed))
        XCTAssertEqual(panel.switches, [false, true])
    }

    func testTurnedOffByHandAfterAFailureStartsFollowing() {
        let keeper = keeper(isAutomatic: true)
        panel.refusesSwitch = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        panel.isAutomatic = false
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(states.last, .state(automatic: .off, following: .following))
        keeper.end(at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.isAutomatic, false)
        XCTAssertEqual(panel.level, 0.5)
    }

    /// The app's own switch takes effect only after the app gave up. That is not the user's doing.
    func testLateSwitchAfterAFailureDoesNotStartFollowing() {
        let keeper = keeper(isAutomatic: true)
        panel.ignoresSwitch = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 1.01)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .failed))
        panel.isAutomatic = false
        run(keeper, for: 5)
        XCTAssertFalse(panel.setsLevel)
        XCTAssertEqual(states.last, .state(automatic: .off, following: .failed))
        XCTAssertTrue(disk.owesAutomatic)
        XCTAssertTrue(keeper.needsAutomaticByHand)
    }

    func testLateSwitchAfterNoSourceOrDisconnectIsNotFollowed() {
        for isDisconnect in [false, true] {
            let keeper = keeper(isAutomatic: true)
            panel.ignoresSwitch = true
            keeper.begin(offset: 0, at: now)
            keeper.receive(source(0.8), at: now)
            isDisconnect ? keeper.end(at: now) : keeper.receive(.noSource, at: now)
            panel.isAutomatic = false
            run(keeper, for: 5)
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.switches, [false, true])
            XCTAssertTrue(disk.owesAutomatic)
        }
    }

    // MARK: Giving automatic brightness back

    func testNoteStaysUntilAutomaticReadsOn() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.ignoresSwitch = true
        keeper.receive(.noSource, at: now)
        XCTAssertEqual(disk, .init(owesAutomatic: true))
        XCTAssertFalse(keeper.needsAutomaticByHand)
        run(keeper, for: 2)
        XCTAssertTrue(keeper.needsAutomaticByHand)
        panel.isAutomatic = true
        run(keeper, for: 2)
        XCTAssertFalse(keeper.needsAutomaticByHand)
        XCTAssertEqual(disk, .init())
        XCTAssertEqual(states.last, .state(automatic: .on, following: .none))
    }

    func testNextStartTurnsAutomaticOn() {
        let keeper = keeper(isAutomatic: false, note: .init(owesAutomatic: true))
        keeper.start(at: now)
        XCTAssertTrue(keeper.isReady)
        run(keeper, for: 2)
        XCTAssertEqual(panel.calls, [.automatic(true), .note(.init())])
    }

    func testNextStartAfterACrashBringsBothBack() {
        let first = keeper(isAutomatic: true)
        first.begin(offset: 0, at: now)
        first.receive(source(0.8), at: now)
        run(first, for: 2)
        let second = restarted(with: disk)
        second.start(at: now)
        XCTAssertFalse(second.isReady)
        run(second, for: 2)
        XCTAssertTrue(second.isReady)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    /// A crash at any moment of giving back leaves enough on disk.
    func testCrashWhileGivingBack() {
        for moment in stride(from: 0.0, through: 1.2, by: 0.1) {
            let first = keeper(isAutomatic: true)
            first.begin(offset: 0, at: now)
            first.receive(source(0.8), at: now)
            run(first, for: 2)
            first.end(at: now)
            run(first, for: moment)
            let second = restarted(with: disk)
            second.start(at: now)
            run(second, for: 2)
            XCTAssertEqual(panel.level, 0.5, "after \(moment)")
            XCTAssertEqual(panel.isAutomatic, true, "after \(moment)")
            XCTAssertEqual(disk, .init(), "after \(moment)")
        }
    }

    func testReconnectWhileGivingBackKeepsTheEarlierValues() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.9), at: now)
        XCTAssertEqual(disk.saved, .init(level: 0.5, isAutomatic: true))
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.9)
        XCTAssertEqual(panel.isAutomatic, false)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    /// Automatic brightness still reads off then, but it was on before the app came.
    func testFollowingAgainWhileAutomaticIsOwedSavesItAsOn() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.ignoresSwitch = true
        keeper.receive(.noSource, at: now)
        run(keeper, for: 0.2)
        panel.ignoresSwitch = false
        keeper.receive(source(0.7), at: now)
        XCTAssertEqual(disk, .init(saved: .init(level: 0.8, isAutomatic: true)))
        run(keeper, for: 2)
        XCTAssertEqual(panel.isAutomatic, false)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    /// The key's level stays, and automatic brightness still comes back.
    func testKeyWhileGivingBack() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        keeper.begin(offset: 0, at: now)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5625)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingBringsBothBackAtOnce() {
        for delay in [0, 0.5, 2] {
            let keeper = keeper(isAutomatic: true)
            keeper.begin(offset: 0, at: now)
            keeper.receive(source(0.8), at: now)
            run(keeper, for: delay)
            keeper.giveBackNow()
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.isAutomatic, true)
            XCTAssertEqual(disk, .init())
            XCTAssertNil(keeper.nextTime(after: now))
        }
    }

    func testQuittingWhileGivingBackFinishesIt() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        keeper.giveBackNow()
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingLeavesTheNoteWhenAutomaticStaysOff() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.ignoresSwitch = true
        keeper.giveBackNow()
        XCTAssertEqual(disk, .init(owesAutomatic: true))
    }

    // MARK: Changes on the iMac

    func testTurnedOnByHandPauses() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.isAutomatic = true
        run(keeper, for: 1.1)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .paused))
        XCTAssertEqual(disk, .init())
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.switches, [false])
        XCTAssertEqual(panel.level, 0.8)
    }

    func testLevelSetOnTheIMacBecomesTheOffset() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.5), at: now)
        run(keeper, for: 3)
        XCTAssertEqual(keeper.offset, 0)
        panel.level = 0.515 // Too little to be the user.
        run(keeper, for: 2)
        XCTAssertEqual(keeper.offset, 0)
        panel.level = 0.75
        run(keeper, for: 2)
        XCTAssertEqual(keeper.offset, 0.25)
        keeper.receive(source(0.25), at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
    }

    /// What a sleeping screen says isn't what the user wants.
    func testLevelOfASleepingScreenIsIgnored() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.5), at: now)
        run(keeper, for: 3)
        panel.isAsleep = true
        panel.level = 0
        run(keeper, for: 3)
        XCTAssertEqual(keeper.offset, 0)
    }

    // MARK: Easing and keys

    func testNewTargetStartsFromThePresentLevel() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 0.5)
        let middle = panel.level!
        XCTAssertTrue(middle > 0.55 && middle < 0.9)
        panel.calls = []
        keeper.receive(source(0.2), at: now)
        run(keeper, for: 0.02)
        guard case .level(let first)? = panel.calls.first else { return XCTFail("no level set") }
        XCTAssertEqual(first, middle, accuracy: 0.03)
        run(keeper, for: 1.1)
        XCTAssertEqual(panel.level, 0.2)
    }

    func testFastKeysMoveAWholeStepEach() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(offset: 0, at: now)
        for _ in 0 ..< 4 {
            keeper.receive(.step(count: 1, fine: false), at: now)
            run(keeper, for: 0.03)
        }
        run(keeper, for: 1)
        XCTAssertEqual(panel.level, 0.75)
        XCTAssertEqual(shown, [0.5625, 0.625, 0.6875, 0.75])
        XCTAssertEqual(panel.switches, [])
    }

    /// The level to come back to is where a key was moving it.
    func testSaveDuringAKeysEaseTakesItsEnd() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(offset: 0, at: now)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 0.03)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(disk.saved?.level, 0.5625)
    }

    func testUnreadableLevelIsNeverSet() {
        let keeper = keeper(isAutomatic: true)
        panel.level = nil
        keeper.begin(offset: 0, at: now)
        keeper.receive(.step(count: 1, fine: false), at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        XCTAssertFalse(panel.setsLevel)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertFalse(panel.setsLevel)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testARefusedLevelIsNoted() {
        let keeper = keeper(isAutomatic: true)
        panel.refusesLevel = true
        keeper.begin(offset: 0, at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        XCTAssertTrue(keeper.wasLevelRefused)
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testNoteSurvivesTheDisk() throws {
        let note = BrightnessNote(saved: .init(level: 0.5, isAutomatic: nil), owesAutomatic: true)
        XCTAssertEqual(BrightnessNote(stored: note.stored), note)
        XCTAssertEqual(BrightnessNote(stored: nil), .init())
        XCTAssertEqual(BrightnessNote(stored: Data("text".utf8)), .init())
        XCTAssertNil(BrightnessNote().stored)
    }
}
