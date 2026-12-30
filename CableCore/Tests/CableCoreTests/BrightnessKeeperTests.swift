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
    /// As if macOS had no built-in screen at the moment.
    var isGone = false { didSet { if isGone { hidden = (level, isAutomatic); level = nil; isAutomatic = nil } else { (level, isAutomatic) = hidden } } }
    private var hidden: (Double?, Bool?) = (nil, nil)
    var calls: [Call] = []

    init(isAutomatic: Bool?) { self.isAutomatic = isAutomatic }

    func setLevel(_ level: Double) -> Bool {
        calls.append(.level(level))
        if !refusesLevel, !isGone { self.level = level }
        return !refusesLevel && !isGone
    }

    func setAutomatic(_ on: Bool) -> Bool {
        calls.append(.automatic(on))
        if !refusesSwitch, !ignoresSwitch, !isGone { isAutomatic = on }
        return !refusesSwitch && !isGone
    }

    var switches: [Bool] { calls.compactMap { if case .automatic(let on) = $0 { on } else { nil } } }
    var setsLevel: Bool { calls.contains { if case .level = $0 { true } else { false } } }
}

/// Reads 0 while it sleeps, and nothing while it is gone.
private final class RoughPanel: BrightnessPanel {
    var isAsleep = false, isGone = false, refusesLevel = false, refusesSwitch = false, ignoresSwitch = false
    private(set) var trueLevel = 0.5, lowest = 0.5
    private(set) var trueAutomatic: Bool

    init(isAutomatic: Bool) { trueAutomatic = isAutomatic }

    var level: Double? { isGone ? nil : isAsleep ? 0 : trueLevel }
    var isAutomatic: Bool? { isGone ? nil : trueAutomatic }

    /// By the user, or by macOS adapting.
    func move(to level: Double) {
        if !isGone, !isAsleep { trueLevel = level }
    }

    func setLevel(_ level: Double) -> Bool {
        guard !isGone, !refusesLevel else { return false }
        trueLevel = level
        lowest = min(lowest, level)
        return true
    }

    func setAutomatic(_ on: Bool) -> Bool {
        guard !isGone, !refusesSwitch else { return false }
        if !ignoresSwitch { trueAutomatic = on }
        return true
    }
}

/// The same numbers in each run.
private struct Random: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

final class BrightnessKeeperTests: XCTestCase {
    private var panel = FakePanel(isAutomatic: true)
    private var disk = BrightnessNote()
    private var states: [BrightnessMessage] = []
    private var shown: [Double] = []
    /// What the Mac was told.
    private var told: [Double] = []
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
        told = []
        let keeper = BrightnessKeeper(panel: panel, note: note) { [unowned self] in
            disk = $0
            panel.calls.append(.note($0))
        }
        keeper.onState = { [unowned self] in states.append($0) }
        keeper.onShow = { [unowned self] in shown.append($0) }
        keeper.onChanged = { [unowned self] in told.append($0) }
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

    /// The level is known a second after a Mac has connected.
    private func begin(_ keeper: BrightnessKeeper) {
        keeper.begin(at: now)
        run(keeper, for: 1)
    }

    private func source(_ level: Double) -> BrightnessMessage { .source(level: level, byKey: false) }

    // MARK: While the Mac's screen sleeps

    func testDimsAndBringsBackLevelAndAutomatic() {
        for isAutomatic in [true, false] {
            let keeper = keeper(isAutomatic: isAutomatic)
            begin(keeper)
            keeper.setDim(true, at: now)
            XCTAssertEqual(panel.calls.first, .note(.init(saved: .init(level: 0.5, isAutomatic: isAutomatic))))
            run(keeper, for: 3)
            XCTAssertEqual(panel.level, 0)
            XCTAssertEqual(panel.isAutomatic, false)
            keeper.setDim(true, at: now)
            keeper.setDim(false, at: now)
            run(keeper, for: 3)
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.isAutomatic, isAutomatic)
            XCTAssertEqual(disk, .init())
            XCTAssertEqual(told, [])
        }
    }

    func testDimWhileFollowingComesBackToTheFollowedLevel() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        let saved = disk
        keeper.setDim(true, at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0)
        XCTAssertEqual(disk, saved)
        keeper.setDim(false, at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(told, [])
        XCTAssertEqual(states.last, .state(automatic: .off, following: .following))
        keeper.end(at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    func testALevelFromTheMacWaitsForTheLight() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        keeper.setDim(true, at: now)
        run(keeper, for: 2)
        keeper.receive(source(0.6), at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0)
        keeper.setDim(false, at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.6)
    }

    /// Disconnected, quit, or crashed and started again.
    func testEveryEndOfDimmingBringsBackBoth() {
        for follows in [false, true] {
            for end in ["disconnect", "quit", "crash"] {
                var keeper = keeper(isAutomatic: true)
                begin(keeper)
                if follows { keeper.receive(source(0.8), at: now) }
                run(keeper, for: 3)
                keeper.setDim(true, at: now)
                run(keeper, for: 3)
                XCTAssertEqual(panel.level, 0)
                switch end {
                case "disconnect": keeper.end(at: now)
                case "quit": keeper.giveBackNow {}
                default:
                    keeper = restarted(with: disk)
                    keeper.start(at: now)
                }
                run(keeper, for: 3)
                XCTAssertEqual(panel.level, 0.5, "\(end), follows: \(follows)")
                XCTAssertEqual(panel.isAutomatic, true, "\(end), follows: \(follows)")
                XCTAssertEqual(disk, .init(), "\(end), follows: \(follows)")
            }
        }
    }

    /// As when the connection ends while dim.
    func testEndingDimOnASleepingScreenWaitsForIt() {
        for follows in [false, true] {
            let keeper = keeper(isAutomatic: true)
            begin(keeper)
            if follows { keeper.receive(source(0.8), at: now) }
            run(keeper, for: 3)
            keeper.setDim(true, at: now)
            run(keeper, for: 3)
            panel.isAsleep = true
            keeper.setDim(false, at: now)
            run(keeper, for: 8)
            keeper.end(at: now)
            run(keeper, for: 60)
            panel.isAsleep = false
            run(keeper, for: 5)
            XCTAssertEqual(panel.level, 0.5, "follows: \(follows)")
            XCTAssertEqual(panel.isAutomatic, true, "follows: \(follows)")
            XCTAssertEqual(disk, .init(), "follows: \(follows)")
        }
    }

    // MARK: Following

    func testNothingHappensWithoutAMac() {
        let keeper = keeper(isAutomatic: true)
        keeper.start(at: now)
        XCTAssertNil(keeper.nextTime(after: now))
        keeper.receive(source(0.8), at: now)
        keeper.giveBackNow {}
        XCTAssertEqual(panel.calls, [])
    }

    func testWithoutFollowingNothingIsTouched() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(.noSource, at: now)
        run(keeper, for: 5)
        keeper.end(at: now)
        run(keeper, for: 5)
        keeper.giveBackNow {}
        XCTAssertEqual(panel.calls, [])
        XCTAssertEqual(states, [.state(automatic: .on, following: .none)])
    }

    func testSavesOnDiskBeforeAnythingIsChanged() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(panel.calls, [.note(.init(saved: .init(level: 0.5, isAutomatic: true))), .automatic(false)])
        run(keeper, for: 1.1)
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(states.last, .state(automatic: .off, following: .following))
    }

    func testDisconnectBringsBackLevelThenAutomaticThenForgets() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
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
        // The level is confirmed first. At no moment is the automatic setting missing on disk.
        XCTAssertEqual(panel.calls.suffix(4), [.level(0.5), .note(.init(saved: .init(level: nil, isAutomatic: true))),
                                               .note(.init(owesAutomatic: true)), .automatic(true)])
        run(keeper, for: 2)
        XCTAssertEqual(disk, .init())
        XCTAssertNil(keeper.nextTime(after: now))
    }

    func testAutomaticThatWasOffStaysOff() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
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
        begin(keeper)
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
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        begin(keeper)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .none))
    }

    // MARK: Switching automatic brightness off

    func testSlowSwitchIsReadAgainAfterASecond() {
        let keeper = keeper(isAutomatic: true)
        panel.ignoresSwitch = true
        begin(keeper)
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
        begin(keeper)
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
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(states.last, .state(automatic: .on, following: .failed))
        XCTAssertEqual(panel.switches, [false, true])
    }

    func testTurnedOffByHandAfterAFailureStartsFollowing() {
        let keeper = keeper(isAutomatic: true)
        panel.refusesSwitch = true
        begin(keeper)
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
        begin(keeper)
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
            begin(keeper)
            keeper.receive(source(0.8), at: now)
            isDisconnect ? keeper.end(at: now) : keeper.receive(.noSource, at: now)
            panel.isAutomatic = false
            run(keeper, for: 5)
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.switches.prefix(2), [false, true])
            XCTAssertFalse(panel.switches.dropFirst().contains(false))
            XCTAssertTrue(disk.owesAutomatic)
        }
    }

    // MARK: Giving automatic brightness back

    func testNoteStaysUntilAutomaticReadsOn() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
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
        begin(first)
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
            begin(first)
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
        keeper.begin(at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        keeper.begin(at: now)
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
        begin(keeper)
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
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        begin(keeper)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level, 0.5625)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingBringsBothBackAtOnce() {
        for delay in [0, 0.5, 2] {
            let keeper = keeper(isAutomatic: true)
            begin(keeper)
            keeper.receive(source(0.8), at: now)
            run(keeper, for: delay)
            keeper.giveBackNow {}
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.isAutomatic, true)
            XCTAssertEqual(disk, .init())
            XCTAssertNil(keeper.nextTime(after: now))
        }
    }

    func testQuittingWhileGivingBackFinishesIt() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 0.2)
        keeper.giveBackNow {}
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingLeavesTheNoteWhenAutomaticStaysOff() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.ignoresSwitch = true
        keeper.giveBackNow {}
        XCTAssertEqual(disk, .init(owesAutomatic: true))
    }

    // MARK: Changes on the iMac

    func testTurnedOnByHandPauses() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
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

    func testALevelSetOnTheIMacIsToldToTheMac() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.5), at: now)
        run(keeper, for: 3)
        XCTAssertEqual(told, [])
        panel.level = 0.515 // Too little to be the user.
        run(keeper, for: 2)
        XCTAssertEqual(told, [])
        panel.level = 0.75
        run(keeper, for: 2)
        XCTAssertEqual(told, [0.75], "once")
        keeper.receive(source(0.75), at: now)
        run(keeper, for: 3)
        XCTAssertEqual(told, [0.75], "the answer is no change by the user")
        XCTAssertEqual(panel.level, 0.75)
    }

    /// What a sleeping screen says isn't what the user wants.
    func testLevelOfASleepingScreenIsIgnored() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.5), at: now)
        run(keeper, for: 3)
        panel.isAsleep = true
        panel.level = 0
        run(keeper, for: 3)
        XCTAssertEqual(told, [])
    }

    // MARK: Easing and keys

    func testNewTargetStartsFromThePresentLevel() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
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
        begin(keeper)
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
        begin(keeper)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 0.03)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(disk.saved?.level, 0.5625)
    }

    func testNothingIsTouchedWhileTheLevelIsUnreadable() {
        let keeper = keeper(isAutomatic: true)
        panel.level = nil
        begin(keeper)
        keeper.receive(.step(count: 1, fine: false), at: now)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 5)
        keeper.end(at: now)
        run(keeper, for: 5)
        XCTAssertEqual(panel.calls, [])
        XCTAssertNil(keeper.nextTime(after: now))
    }

    /// Otherwise the MacBook would get the level that never changed.
    func testARefusedLevelIsNotTheUsersChange() {
        let keeper = keeper(isAutomatic: false)
        panel.refusesLevel = true
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 4)
        XCTAssertTrue(keeper.wasLevelRefused)
        XCTAssertEqual(told, [])
    }

    // MARK: A level that could not be given back

    /// Followed to 0.9, with 0.5 and `isAutomatic` saved, and then crashed.
    private func crashed(isAutomatic: Bool = true) -> BrightnessNote {
        let keeper = keeper(isAutomatic: isAutomatic)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        return disk
    }

    func testStartWithoutTheScreenGivesBothBackLater() {
        let note = crashed()
        panel.isGone = true
        let keeper = restarted(with: note)
        keeper.start(at: now)
        XCTAssertTrue(keeper.isReady)
        run(keeper, for: 100)
        XCTAssertEqual(disk.saved?.level, 0.5)
        XCTAssertTrue(disk.owesAutomatic)
        panel.isGone = false
        XCTAssertEqual(panel.level, 0.9)
        run(keeper, for: 5)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
        XCTAssertNil(keeper.nextTime(after: now))
    }

    func testStartWithoutTheScreenThenQuitThenStart() {
        let note = crashed()
        panel.isGone = true
        let second = restarted(with: note)
        second.start(at: now)
        run(second, for: 3)
        second.giveBackNow {}
        XCTAssertEqual(disk.saved?.level, 0.5)
        XCTAssertTrue(disk.owesAutomatic)
        panel.isGone = false
        let third = restarted(with: disk)
        third.start(at: now)
        run(third, for: 3)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingWithARefusedLevelKeepsItForTheNextStart() {
        let first = keeper(isAutomatic: true)
        begin(first)
        first.receive(source(0.9), at: now)
        run(first, for: 2)
        panel.refusesLevel = true
        first.giveBackNow {}
        XCTAssertEqual(panel.level, 0.9)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk.saved?.level, 0.5)
        panel.refusesLevel = false
        let second = restarted(with: disk)
        second.start(at: now)
        run(second, for: 2)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(disk, .init())
    }

    func testQuittingWaitsForALevelThatArrivesLate() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        var pauses = 0
        keeper.giveBackNow {
            pauses += 1
            if pauses == 3 { panel.refusesLevel = false }
        }
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(disk, .init())
        XCTAssertLessThan(pauses, 10)
    }

    func testRefusedLevelIsTriedAgain() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        run(keeper, for: 5)
        XCTAssertTrue(keeper.isReady)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk.saved?.level, 0.5)
        panel.refusesLevel = false
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(disk, .init())
    }

    /// By hand or by macOS's own adapting: somebody else decides about the level now.
    func testALevelThatMovedIsNotGivenBackAnymore() {
        for isAutomatic in [true, false] {
            let keeper = keeper(isAutomatic: isAutomatic)
            begin(keeper)
            keeper.receive(source(0.9), at: now)
            run(keeper, for: 2)
            panel.refusesLevel = true
            keeper.end(at: now)
            run(keeper, for: 5)
            panel.refusesLevel = false
            panel.level = 0.7
            run(keeper, for: 5)
            XCTAssertEqual(panel.level, 0.7)
            XCTAssertEqual(disk, .init())
        }
    }

    func testALevelThatMovedWhileTheAppWasClosedStays() {
        let first = keeper(isAutomatic: true)
        begin(first)
        first.receive(source(0.9), at: now)
        run(first, for: 2)
        panel.refusesLevel = true
        first.giveBackNow {}
        panel.refusesLevel = false
        panel.level = 0.3
        let second = restarted(with: disk)
        second.start(at: now)
        run(second, for: 3)
        XCTAssertEqual(panel.level, 0.3)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testAKeyEndsTheTries() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        run(keeper, for: 2)
        panel.refusesLevel = false
        keeper.begin(at: now)
        keeper.receive(.step(count: -1, fine: false), at: now)
        run(keeper, for: 4)
        XCTAssertEqual(panel.level!, 0.875, accuracy: 0.0001)
        XCTAssertEqual(disk, .init())
    }

    func testALevelRefusedForGoodIsDropped() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        run(keeper, for: 90)
        XCTAssertEqual(disk, .init())
        XCTAssertNil(keeper.nextTime(after: now))
    }

    func testFollowingAgainKeepsALevelThatIsStillOwed() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        run(keeper, for: 3)
        panel.refusesLevel = false
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(disk, .init(saved: .init(level: 0.5, isAutomatic: true)))
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.8)
        keeper.end(at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    func testSavedOffIsKeptUntilItReadsOff() {
        let note = crashed(isAutomatic: false)
        panel.isAutomatic = true
        panel.refusesSwitch = true
        let keeper = restarted(with: note)
        keeper.start(at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(disk.saved, .init(level: nil, isAutomatic: false))
        panel.refusesSwitch = false
        run(keeper, for: 2)
        XCTAssertEqual(panel.isAutomatic, false)
        XCTAssertEqual(disk, .init())
        // From here on, it is the user's.
        panel.isAutomatic = true
        run(keeper, for: 5)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    /// Every second at first, then once a minute and when the screen wakes.
    func testAutomaticIsTriedAgainMoreAndMoreSlowly() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.ignoresSwitch = true
        keeper.end(at: now)
        run(keeper, for: 40)
        let count = panel.switches.count
        XCTAssertTrue((30 ... 33).contains(count))
        XCTAssertTrue(keeper.needsAutomaticByHand)
        run(keeper, for: 180)
        XCTAssertTrue((3 ... 4).contains(panel.switches.count - count))
        panel.isAsleep = true
        run(keeper, for: 3)
        panel.ignoresSwitch = false
        panel.isAsleep = false
        run(keeper, for: 4)
        XCTAssertEqual(panel.isAutomatic, true)
        XCTAssertEqual(disk, .init())
    }

    func testAnEmptyNoteGoesAway() {
        let keeper = keeper(isAutomatic: true, note: .init(saved: .init(level: nil, isAutomatic: nil)))
        keeper.start(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(panel.calls, [.note(.init())])
        XCTAssertNil(keeper.nextTime(after: now))
    }

    func testQuittingDuringSleepKeepsWhereTheLevelWasLeft() {
        let first = keeper(isAutomatic: true)
        begin(first)
        first.receive(source(0.9), at: now)
        run(first, for: 2)
        panel.refusesLevel = true
        first.end(at: now)
        run(first, for: 3)
        panel.isAsleep = true
        first.giveBackNow {}
        XCTAssertEqual(disk.saved?.leftAt, 0.9)
        (panel.isAsleep, panel.refusesLevel, panel.level) = (false, false, 0.3)
        let second = restarted(with: disk)
        second.start(at: now)
        run(second, for: 3)
        XCTAssertEqual(panel.level, 0.3)
        XCTAssertEqual(disk, .init())
    }

    /// macOS adapts in steps that are too small to see one by one.
    func testASlowDriftEndsTheTries() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        for _ in 0 ..< 10 {
            run(keeper, for: 1)
            panel.level! -= 0.01
        }
        panel.refusesLevel = false
        run(keeper, for: 5)
        XCTAssertEqual(panel.level!, 0.8, accuracy: 0.0001)
        XCTAssertEqual(disk, .init())
    }

    func testALevelThatMovedDuringSleepStays() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 3)
        panel.isAsleep = true
        keeper.end(at: now)
        run(keeper, for: 5)
        XCTAssertEqual(panel.isAutomatic, true)
        (panel.isAsleep, panel.level) = (false, 0.3)
        run(keeper, for: 5)
        XCTAssertEqual(panel.level, 0.3)
        XCTAssertEqual(disk, .init())
    }

    /// The screen still has the level of the last time, so it is still owed.
    func testAnOlderLevelSurvivesASwitchThatFailsOrIsCalledOff() {
        for isCalledOff in [false, true] {
            let keeper = keeper(isAutomatic: true)
            begin(keeper)
            keeper.receive(source(0.9), at: now)
            run(keeper, for: 2)
            panel.refusesLevel = true
            keeper.end(at: now)
            run(keeper, for: 3)
            begin(keeper)
            panel.ignoresSwitch = true
            keeper.receive(source(0.8), at: now)
            if isCalledOff { keeper.receive(.noSource, at: now) }
            run(keeper, for: 3)
            XCTAssertEqual(disk.saved?.level, 0.5)
            (panel.refusesLevel, panel.ignoresSwitch) = (false, false)
            run(keeper, for: 3)
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.isAutomatic, true)
            XCTAssertEqual(disk, .init())
        }
    }

    // MARK: Anything in any order

    /// After whatever happened, one start with a healthy screen puts everything right.
    func testRandomOrder() {
        for seed in 1 ... 3000 as ClosedRange<UInt64> {
            var random = Random(state: seed)
            let wasAutomatic = Bool.random(using: &random)
            let rough = RoughPanel(isAutomatic: wasAutomatic)
            var note = BrightnessNote(), history: [String] = []
            func start() -> BrightnessKeeper {
                let keeper = BrightnessKeeper(panel: rough, note: note) { note = $0 }
                keeper.start(at: now)
                return keeper
            }
            var keeper = start()
            for _ in 0 ..< 25 {
                let level = Double.random(in: 0 ... 1, using: &random)
                let action = Int.random(in: 0 ..< 16, using: &random)
                history.append("\(action)")
                switch action {
                case 0, 1: keeper.begin(at: now)
                case 2, 3, 4: keeper.receive(.source(level: level, byKey: level > 0.8), at: now)
                case 5: keeper.receive(.step(count: level < 0.5 ? -1 : 1, fine: false), at: now)
                case 6: keeper.receive(.noSource, at: now)
                case 7: keeper.end(at: now)
                case 8: rough.isAsleep.toggle()
                case 9: rough.isGone.toggle()
                case 10: rough.refusesLevel.toggle()
                case 11: rough.refusesSwitch.toggle()
                case 12: rough.ignoresSwitch.toggle()
                case 13: rough.move(to: max(level, 1.0 / 16))
                case 14: keeper = start()
                default:
                    keeper.giveBackNow {}
                    keeper = start()
                }
                run(keeper, for: [0, 0.2, 1, 3].randomElement(using: &random)!)
            }
            if Bool.random(using: &random) { keeper.giveBackNow {} }
            rough.isAsleep = false
            rough.isGone = false
            rough.refusesLevel = false
            rough.refusesSwitch = false
            rough.ignoresSwitch = false
            keeper = start()
            run(keeper, for: 5)
            let order = "seed \(seed): \(history.joined(separator: " "))"
            XCTAssertEqual(rough.trueAutomatic, wasAutomatic, order)
            XCTAssertGreaterThanOrEqual(rough.lowest, 1.0 / 16, order)
            XCTAssertEqual(note, .init(), order)
            XCTAssertNil(keeper.nextTime(after: now), order)
        }
    }

    // MARK: Saving

    func testAutomaticThatCannotBeReadWhileSavingWasOn() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        panel.isAutomatic = nil
        keeper.receive(source(0.8), at: now)
        XCTAssertEqual(disk.saved, .init(level: 0.5, isAutomatic: true))
        run(keeper, for: 2)
        keeper.end(at: now)
        run(keeper, for: 3)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    /// Nothing changes before the iMac's own values are on disk, and a sleeping screen doesn't tell them.
    func testFollowingWaitsUntilTheScreenCanBeRead() {
        for isGone in [false, true] {
            let keeper = keeper(isAutomatic: true)
            if isGone { panel.isGone = true } else { (panel.isAsleep, panel.level) = (true, 0) }
            begin(keeper)
            keeper.receive(source(0.7), at: now)
            keeper.receive(source(0.8), at: now)
            run(keeper, for: 5)
            XCTAssertEqual(panel.calls, [])
            if isGone { panel.isGone = false } else { (panel.isAsleep, panel.level) = (false, 0.5) }
            run(keeper, for: 5)
            XCTAssertEqual(disk.saved, .init(level: 0.5, isAutomatic: true))
            XCTAssertEqual(panel.level, 0.8)
            keeper.end(at: now)
            run(keeper, for: 3)
            XCTAssertEqual(panel.level, 0.5)
            XCTAssertEqual(panel.isAutomatic, true)
            XCTAssertEqual(disk, .init())
        }
    }

    func testAWaitingLevelIsDroppedWhenFollowingEnds() {
        for isDisconnect in [false, true] {
            let keeper = keeper(isAutomatic: true)
            panel.isAsleep = true
            begin(keeper)
            keeper.receive(source(0.8), at: now)
            isDisconnect ? keeper.end(at: now) : keeper.receive(.noSource, at: now)
            panel.isAsleep = false
            run(keeper, for: 5)
            XCTAssertEqual(panel.calls, [])
        }
    }

    /// Turned off by hand after a failure starts following too, and saves.
    func testFollowingByHandWaitsForTheScreen() {
        let keeper = keeper(isAutomatic: true)
        panel.refusesSwitch = true
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        (panel.isAsleep, panel.level, panel.isAutomatic) = (true, 0, false)
        run(keeper, for: 5)
        XCTAssertEqual(disk, .init())
        (panel.isAsleep, panel.level) = (false, 0.5)
        run(keeper, for: 5)
        XCTAssertEqual(disk.saved, .init(level: 0.5, isAutomatic: false))
        XCTAssertEqual(panel.level, 0.8)
    }

    /// An ease from what a sleeping screen reads could begin at 0.
    func testEasesWaitForASleepingScreen() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        (panel.isAsleep, panel.level) = (true, 0)
        panel.calls = []
        keeper.receive(source(0.6), at: now)
        run(keeper, for: 5)
        XCTAssertFalse(panel.setsLevel)
        (panel.isAsleep, panel.level) = (false, 0.8)
        run(keeper, for: 5)
        XCTAssertEqual(panel.level!, 0.6, accuracy: 0.0001)
        XCTAssertEqual(told, [])
    }

    func testAWaitingEaseIsDroppedWhenFollowingStops() {
        for isByHand in [false, true] {
            let keeper = keeper(isAutomatic: true)
            begin(keeper)
            keeper.receive(source(0.8), at: now)
            run(keeper, for: 3)
            (panel.isAsleep, panel.level) = (true, 0)
            keeper.receive(source(0.6), at: now)
            if isByHand { panel.isAutomatic = true } else { keeper.receive(.noSource, at: now) }
            run(keeper, for: 3)
            (panel.isAsleep, panel.level) = (false, 0.8)
            run(keeper, for: 5)
            XCTAssertEqual(panel.level, 0.8)
            XCTAssertEqual(panel.isAutomatic, true)
            XCTAssertEqual(disk, .init())
        }
    }

    /// Right after waking, the level may still be on its way up.
    func testALevelRightAfterWakingIsNotBelieved() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 3)
        (panel.isAsleep, panel.level) = (true, 0)
        run(keeper, for: 3)
        (panel.isAsleep, panel.level) = (false, 0.3)
        run(keeper, for: 1)
        panel.level = 0.8
        run(keeper, for: 5)
        XCTAssertEqual(told, [])
    }

    /// What it reads while asleep doesn't prove that the level arrived.
    func testALevelGivenBackDuringSleepIsCheckedAfterwards() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.isAsleep = true
        keeper.end(at: now)
        run(keeper, for: 5)
        XCTAssertEqual(disk.saved?.level, 0.5)
        panel.level = 0.8
        panel.isAsleep = false
        run(keeper, for: 4)
        XCTAssertEqual(panel.level, 0.5)
        XCTAssertEqual(disk, .init())
    }

    func testNoteSurvivesTheDisk() throws {
        let note = BrightnessNote(saved: .init(level: 0.5, isAutomatic: nil), owesAutomatic: true)
        XCTAssertEqual(BrightnessNote(stored: note.stored), note)
        XCTAssertEqual(BrightnessNote(stored: nil), .init())
        XCTAssertEqual(BrightnessNote(stored: Data("text".utf8)), .init())
        XCTAssertNil(BrightnessNote().stored)
    }

    // MARK: Found while wiring it in

    /// Automatic brightness decides again from then on.
    func testAnEaseEndsWithFollowing() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(source(0.9), at: now)
        run(keeper, for: 0.3)
        keeper.receive(.noSource, at: now)
        let level = panel.level!
        (panel.isAsleep, panel.level) = (true, 0)
        run(keeper, for: 5)
        (panel.isAsleep, panel.level) = (false, level)
        panel.calls = []
        run(keeper, for: 5)
        XCTAssertFalse(panel.setsLevel)
        XCTAssertEqual(panel.level, level)
        XCTAssertEqual(panel.isAutomatic, true)
    }

    /// A press from before the sleep must not move the level hours later.
    func testAnInterruptedKeyIsForgotten() {
        let keeper = keeper(isAutomatic: true)
        begin(keeper)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 0.05)
        (panel.isAsleep, panel.level) = (true, 0)
        run(keeper, for: 5)
        (panel.isAsleep, panel.level) = (false, 0.5)
        panel.calls = []
        run(keeper, for: 5)
        XCTAssertFalse(panel.setsLevel)
    }

    func testQuittingRightAfterWakingKeepsALevelJustChosen() {
        let keeper = keeper(isAutomatic: false)
        begin(keeper)
        keeper.receive(source(0.8), at: now)
        run(keeper, for: 2)
        panel.refusesLevel = true
        keeper.end(at: now)
        run(keeper, for: 2)
        XCTAssertEqual(disk.saved?.leftAt, 0.8)
        panel.refusesLevel = false
        panel.isAsleep = true
        run(keeper, for: 3)
        (panel.isAsleep, panel.level) = (false, 0.3)
        keeper.giveBackNow {}
        XCTAssertEqual(panel.level, 0.3)
        XCTAssertEqual(disk, .init())
    }

    /// A Mac that connects wakes the screen, whose level then still rises.
    func testARisingLevelIsNotSaved() {
        let keeper = keeper(isAutomatic: true)
        panel.level = 0.02
        keeper.begin(at: now)
        keeper.receive(source(0.8), at: now)
        for level in [0.02, 0.1, 0.3, 0.5] {
            panel.level = level
            XCTAssertEqual(panel.calls, [])
            run(keeper, for: 0.9)
        }
        run(keeper, for: 5)
        XCTAssertEqual(disk.saved, .init(level: 0.5, isAutomatic: true))
        XCTAssertEqual(panel.level, 0.8)
        XCTAssertEqual(told, [])
    }

    func testAKeyDoesNotStartFromARisingLevel() {
        let keeper = keeper(isAutomatic: true)
        panel.level = 0.02
        keeper.begin(at: now)
        keeper.receive(.step(count: 1, fine: false), at: now)
        panel.level = 0.5
        run(keeper, for: 5)
        XCTAssertEqual(panel.level!, 0.5625, accuracy: 0.0001)
    }

    // MARK: Keys before the level is known

    /// The Mac swallowed the key already, so nobody else changes anything for it.
    func testKeysRightAfterConnectingCount() {
        let keeper = keeper(isAutomatic: true)
        keeper.begin(at: now)
        run(keeper, for: 0.5)
        keeper.receive(.step(count: 1, fine: false), at: now)
        keeper.receive(.step(count: 1, fine: true), at: now)
        XCTAssertFalse(panel.setsLevel)
        run(keeper, for: 2)
        XCTAssertEqual(panel.level!, 0.578125, accuracy: 0.0001)
        XCTAssertEqual(shown.last!, 0.578125, accuracy: 0.0001)
        panel.calls = []
        run(keeper, for: 5)
        XCTAssertFalse(panel.setsLevel, "only once")
    }

    func testNoSourceKeepsAWaitingKeyAndDisconnectingDoesNot() {
        for isDisconnect in [false, true] {
            let keeper = keeper(isAutomatic: true)
            keeper.begin(at: now)
            keeper.receive(.step(count: 1, fine: false), at: now)
            if isDisconnect {
                keeper.end(at: now)
                keeper.begin(at: now)
            } else {
                keeper.receive(.noSource, at: now)
            }
            run(keeper, for: 3)
            XCTAssertEqual(panel.level!, isDisconnect ? 0.5 : 0.5625, accuracy: 0.0001)
        }
    }

    func testAWaitingKeyAfterAWaitingSourceStartsFromIt() {
        let keeper = keeper(isAutomatic: false)
        keeper.begin(at: now)
        keeper.receive(source(0.2), at: now)
        keeper.receive(source(0.3), at: now)
        keeper.receive(.step(count: 1, fine: false), at: now)
        run(keeper, for: 4)
        XCTAssertEqual(panel.level!, 0.375, accuracy: 0.0001)
    }

    /// The level stays unknown while the iMac's screen is off. Nobody wants a hundred steps when it wakes.
    func testWaitingKeysEndAtTheLowestLevel() {
        let keeper = keeper(isAutomatic: true)
        panel.isAsleep = true
        keeper.begin(at: now)
        for _ in 0 ..< 1000 { keeper.receive(.step(count: -1, fine: false), at: now) }
        panel.isAsleep = false
        run(keeper, for: 5)
        XCTAssertEqual(panel.level!, 0.0625, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(shown.count, 64)
    }

    // MARK: A pause, with both sides

    /// Follows a MacBook with the level 0.5 until the user turns the iMac's automatic brightness on.
    private func pausedByTheUser() -> (BrightnessKeeper, FollowingMac) {
        let keeper = keeper(isAutomatic: true), mac = FollowingMac()
        connect(mac, to: keeper)
        XCTAssertEqual(panel.isAutomatic, false)
        XCTAssertEqual(mac.setup.following, .following)
        panel.isAutomatic = true
        run(keeper, with: mac, for: 3)
        XCTAssertTrue(mac.setup.isPaused)
        panel.calls = []
        return (keeper, mac)
    }

    private func connect(_ mac: FollowingMac, to keeper: BrightnessKeeper) {
        keeper.begin(at: now)
        mac.connected()
        run(keeper, with: mac, for: 3)
    }

    /// Messages cross once in each tenth of a second, and the Mac looks at its screen as often.
    private func run(_ keeper: BrightnessKeeper, with mac: FollowingMac, for seconds: Double) {
        for _ in 0 ..< Int(seconds * 10) {
            mac.messages(at: now).forEach { keeper.receive($0, at: now) }
            run(keeper, for: 0.1)
            states.forEach(mac.received)
            states = []
        }
    }

    private func assertPaused(_ keeper: BrightnessKeeper, _ mac: FollowingMac, _ what: String) {
        run(keeper, with: mac, for: 5)
        XCTAssertEqual(panel.switches, [], what)
        XCTAssertFalse(panel.setsLevel, what)
        XCTAssertTrue(mac.setup.isPaused, what)
    }

    func testAPauseOutlivesTheLid() {
        let (keeper, mac) = pausedByTheUser()
        mac.isLidClosed = true
        run(keeper, with: mac, for: 3)
        mac.isLidClosed = false
        assertPaused(keeper, mac, "after the lid")
        mac.setup.followAgain()
        run(keeper, with: mac, for: 3)
        XCTAssertEqual(panel.switches, [false])
        XCTAssertEqual(mac.setup.following, .following)
    }

    func testAPauseOutlivesTheConnection() {
        let (keeper, mac) = pausedByTheUser()
        mac.disconnected()
        keeper.end(at: now)
        run(keeper, for: 20)
        connect(mac, to: keeper)
        assertPaused(keeper, mac, "after 20 seconds without a connection")
        // Another start of the Mac's app, which has only what it saved.
        let restarted = FollowingMac()
        restarted.savedPause = mac.savedPause
        keeper.end(at: now)
        connect(restarted, to: keeper)
        assertPaused(keeper, restarted, "after a restart")
    }

    func testAPauseOutlivesTheDisplay() {
        let (keeper, mac) = pausedByTheUser()
        mac.setup.pictureEnded()
        mac.news.disconnected()
        keeper.end(at: now)
        run(keeper, for: 5)
        keeper.begin(at: now)
        mac.news.connected()
        assertPaused(keeper, mac, "after the display was off")
    }

    /// Following goes on by itself then, also when the iMac has forgotten the pause.
    func testTurningItOffByHandEndsAPause() {
        let (keeper, mac) = pausedByTheUser()
        mac.isLidClosed = true
        run(keeper, with: mac, for: 3)
        mac.isLidClosed = false
        run(keeper, with: mac, for: 3)
        panel.isAutomatic = false
        run(keeper, with: mac, for: 3)
        XCTAssertEqual(mac.setup.following, .following)
        XCTAssertFalse(mac.savedPause)
        XCTAssertEqual(panel.switches, [])
        // The user turned it off, so it stays off.
        _ = mac.setup.switched(isOn: false)
        mac.news.follow(false)
        run(keeper, with: mac, for: 5)
        XCTAssertEqual(panel.isAutomatic, false)
        XCTAssertTrue(mac.setup.mayTurnOnAgain)
    }
}

/// The Mac's side of following, put together as in its app.
private final class FollowingMac {
    var setup = BrightnessSetup()
    var news = SourceNews()
    var isLidClosed = false
    /// On its disk.
    var savedPause = false

    init() { news.follow(true) }

    func connected() {
        setup.connected(knownUnreadable: false, isPaused: savedPause)
        news.connected()
    }

    func disconnected() {
        setup.disconnected()
        news.disconnected()
    }

    func received(_ state: BrightnessMessage) {
        guard case .state(let automatic, let following) = state else { return }
        _ = setup.received(automatic: automatic, following: following)
        savedPause = setup.isPaused
    }

    func messages(at time: TimeInterval) -> [BrightnessMessage] {
        news.pause(setup.isPaused)
        news.read(level: isLidClosed ? nil : 0.5, isLidClosed: isLidClosed, at: time)
        return news.messages(at: time)
    }
}
