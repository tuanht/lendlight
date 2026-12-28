import CableCore
import XCTest

final class LevelChangesTests: XCTestCase {
    func testEachChangeCountsOnce() {
        var changes = LevelChanges(level: 0.5)
        XCTAssertFalse(changes.isNew(0.5))
        XCTAssertTrue(changes.isNew(0.6))
        // The check once a second finds what the message told already, rounded in another way.
        XCTAssertFalse(changes.isNew(0.60002))
    }

    func testSlowChangesAddUp() {
        var changes = LevelChanges(level: 0.5)
        XCTAssertFalse(changes.isNew(0.5006))
        XCTAssertTrue(changes.isNew(0.5012))
    }

    func testFirstLevelIsNew() {
        var changes = LevelChanges(level: nil)
        XCTAssertTrue(changes.isNew(0))
        XCTAssertFalse(changes.isNew(0))
    }
}
