import XCTest
import CableCore

final class LinkEstimateTests: XCTestCase {
    /// What 60 frames a second of so many tiles need, in MB/s of full color.
    private func need(_ tiles: Int) -> Double { Double(tiles * 12_288 * 60) / 1e6 }

    /// A stall: frames are held back for 80 ms, and nothing is confirmed meanwhile.
    private func stall(_ link: inout LinkEstimate, at time: TimeInterval) {
        link.frameHeld(at: time)
        link.switchedToReduced(at: time + 0.08)
        link.framePassed()
    }

    func testStartsWithTheSlowestThunderboltNetwork() {
        let link = LinkEstimate()
        XCTAssertTrue(link.fitsFullColor(tiles: 1356), "\(need(1356)) MB/s")
        XCTAssertFalse(link.fitsFullColor(tiles: 1357))
    }

    func testMeasuresWhatIsConfirmedWhileFramesAreHeld() {
        var link = LinkEstimate()
        link.confirmed(tiles: 1_000_000) // Before any frame was held, so it doesn't count.
        link.frameHeld(at: 1)
        link.confirmed(tiles: 7_000)
        link.frameHeld(at: 1.03)
        link.confirmed(tiles: 7_000)
        link.switchedToReduced(at: 1.1)
        XCTAssertEqual(link.bytesPerSecond, 14_000 * 12_288 / 0.1, accuracy: 1000)
    }

    /// One every 4 seconds for 3 hours.
    func testStallsDoNotAddUp() {
        var link = LinkEstimate()
        for i in 0 ..< 2700 {
            stall(&link, at: Double(i) * 4)
            XCTAssertTrue(link.fitsFullColor(tiles: 640), "stall \(i)")
        }
    }

    func testRecoversFromAWrongEstimate() {
        var link = LinkEstimate()
        for i in 0 ..< 6 { stall(&link, at: Double(i) * 0.4) }
        XCTAssertFalse(link.fitsFullColor(tiles: 100))
        stall(&link, at: 60)
        XCTAssertTrue(link.fitsFullColor(tiles: 640))
    }

    /// Plays a video over a link of `speed` MB/s, with up to 3 frames under way, and returns when the format changed.
    private func play(tiles: Int, speed: Double, seconds: Double) -> [(time: TimeInterval, format: PixelFormat)] {
        var policy = ColorPolicy(), link = LinkEstimate(), format = PixelFormat.bgr24
        var underWay: [TimeInterval] = [], waits = false, linkFreeAt = 0.0, changes: [(TimeInterval, PixelFormat)] = []
        func send(at time: TimeInterval) {
            let bytes = Double(tiles * 12_288) * (format == .nv12 ? 0.5 : 1)
            linkFreeAt = max(linkFreeAt, time) + bytes / (speed * 1e6)
            underWay.append(linkFreeAt)
        }
        for frame in 0 ..< Int(seconds * 60) {
            let time = Double(frame) / 60
            while let done = underWay.first, done <= time {
                underWay.removeFirst()
                link.confirmed(tiles: tiles)
                if waits { send(at: done); waits = false }
            }
            let isHeld = underWay.count >= 3
            if isHeld { waits = true; link.frameHeld(at: time) } else { link.framePassed(); send(at: time) }
            let wanted = policy.frameArrived(linkBusy: isHeld, fitsFullColor: link.fitsFullColor(tiles: tiles), at: time)
            if wanted != format {
                if wanted == .nv12 { link.switchedToReduced(at: time) }
                format = wanted
                changes.append((time, format))
            }
        }
        return changes
    }

    /// From links far too slow for the video to one that is only just too slow.
    func testVideoSettlesInReducedColor() {
        for tiles in [300, 640, 1500, 3600] {
            for share in [0.55, 0.7, 0.9, 0.95, 0.97] {
                let changes = play(tiles: tiles, speed: need(tiles) * share, seconds: 60)
                XCTAssertEqual(changes.last?.format, .nv12, "\(tiles) tiles, \(share)")
                XCTAssertLessThan(changes.last?.time ?? 60, 10, "\(tiles) tiles, \(share)")
            }
        }
    }

    func testVideoThatFitsStaysInFullColor() {
        XCTAssertEqual(play(tiles: 640, speed: need(640) * 1.1, seconds: 60).count, 0)
    }

    func testSlowLinkIsRecognized() {
        var link = LinkEstimate()
        // 100 MB/s: some tiles are confirmed, but few.
        for i in 0 ..< 4 {
            let time = Double(i) * 0.4
            link.frameHeld(at: time)
            link.confirmed(tiles: 650)
            link.switchedToReduced(at: time + 0.08)
            link.framePassed()
        }
        XCTAssertEqual(link.bytesPerSecond / 1e6, 100, accuracy: 1)
    }
}
