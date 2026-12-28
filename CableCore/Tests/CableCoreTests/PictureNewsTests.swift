import CableCore
import XCTest

final class PictureNewsTests: XCTestCase {
    /// As the iMac reads them.
    private func text(_ messages: [Message]) throws -> [String] {
        try messages.map {
            $0.type == .mode ? try ModeMessage(decoding: $0.payload).rawValue : try ScreenStatus(decoding: $0.payload)!.rawValue
        }
    }

    func testNoStatusBeforeTheFirstMode() throws {
        var news = PictureNews()
        XCTAssertEqual(try text(news.report(.asleep)), [])
        XCTAssertEqual(try text(news.use(.display)), ["display", "asleep"])
        XCTAssertTrue(news.isOn)
    }

    func testOnlyChangesAreReported() throws {
        var news = PictureNews()
        _ = news.report(.active)
        _ = news.use(.display)
        XCTAssertEqual(try text(news.report(.active)), [])
        XCTAssertEqual(try text(news.report(.locked)), ["locked"])
        XCTAssertEqual(try text(news.use(.display)), ["display"])
    }

    func testEachConnectionHearsEverything() throws {
        var news = PictureNews()
        _ = news.report(.locked)
        _ = news.use(.display)
        news.startConnection()
        XCTAssertFalse(news.isOn)
        XCTAssertEqual(try text(news.report(.active)), [])
        XCTAssertEqual(try text(news.use(.idle)), ["idle", "active"])
        XCTAssertFalse(news.isOn)
    }

    /// The Mac reports `active` while its user has disconnected the display. The iMac's user then wants to see the screen of
    /// a Mac that sleeps, which must not send the iMac to sleep.
    func testShowingTheDisplayOfASleepingMacLeavesTheIMacAwake() throws {
        var news = PictureNews(), screen = IMacScreen(), sent: [Message] = []
        sent += news.report(.active) + news.use(.idle)
        sent += news.showDisplay(with: .asleep)
        XCTAssertEqual(try text(sent), ["idle", "active", "asleep", "display"])
        for message in sent {
            let event: IMacScreen.Event = message.type == .mode
                ? .display(isOn: try ModeMessage(decoding: message.payload) == .display)
                : .status(try ScreenStatus(decoding: message.payload)!)
            XCTAssertNil(screen.handle(event, at: 50))
        }
        XCTAssertFalse(screen.staysAwake)
    }
}
