import CableCore
import XCTest

final class PictureVisibilityTests: XCTestCase {
    private func shown() -> PictureVisibility {
        var picture = PictureVisibility()
        picture.macUses(isOn: true)
        return picture
    }

    func testFollowsTheMac() {
        var picture = PictureVisibility()
        XCTAssertNil(picture.isOn)
        XCTAssertFalse(picture.isShown)
        picture.macUses(isOn: true)
        XCTAssertTrue(picture.isShown)
        picture.macUses(isOn: false)
        XCTAssertFalse(picture.isShown)
        XCTAssertEqual(picture.isOn, false)
    }

    /// The Mac also says `display` again after waking, perhaps before it heard of the click.
    func testARepeatedDisplayDoesNotBringBackWhatTheUserHid() {
        var picture = shown()
        picture.userHides()
        XCTAssertFalse(picture.isShown)
        XCTAssertEqual(picture.isOn, true, "frames may still come")
        picture.macUses(isOn: true)
        XCTAssertFalse(picture.isShown)
        picture.macUses(isOn: false)
        picture.macUses(isOn: true)
        XCTAssertTrue(picture.isShown)
    }

    /// It starts with a keyframe, so only with the next `display`.
    func testTheUserShowsItAgain() {
        var picture = shown()
        picture.userHides()
        picture.userShows()
        XCTAssertFalse(picture.isShown)
        picture.macUses(isOn: true)
        XCTAssertTrue(picture.isShown)
        picture.userHides()
        picture.userShows()
        picture.userHides()
        picture.macUses(isOn: true)
        XCTAssertFalse(picture.isShown, "the last click counts")
    }

    /// The Mac doesn't answer with `idle` when it already is.
    func testHidingAPictureThatIsOffHidesNoLaterOne() {
        var picture = shown()
        picture.macUses(isOn: false)
        picture.userHides()
        picture.macUses(isOn: true)
        XCTAssertTrue(picture.isShown)
    }

    func testHidingBeforeTheFirstModeCounts() {
        var picture = PictureVisibility()
        picture.userHides()
        picture.macUses(isOn: true)
        XCTAssertFalse(picture.isShown)
    }
}
