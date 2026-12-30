import XCTest
@testable import CableCore

final class AppIdentifierTests: XCTestCase {
    /// A debug build is another app for macOS. But only one of the two may run, so each has to find the other.
    func testBothBuildsKnowEachOther() {
        for build in ["dev.lendlight.receiver", "dev.lendlight.receiver.debug"] {
            XCTAssertEqual(AppIdentifier.release(build), "dev.lendlight.receiver")
            XCTAssertEqual(AppIdentifier.both(build), ["dev.lendlight.receiver", "dev.lendlight.receiver.debug"])
        }
    }

    /// Each build has its own keys, so a test never changes the pairing of the release.
    func testADebugBuildHasItsOwnKeys() throws {
        for app in ["dev.lendlight.sender", "dev.lendlight.receiver"] {
            XCTAssertNotNil(KeyFolder(bundleIdentifier: app + ".debug"))
            XCTAssertNotNil(Keychain(bundleIdentifier: app + ".debug"))
        }
        XCTAssertNil(KeyFolder(bundleIdentifier: "dev.lendlight.test.debug"))
    }
}
