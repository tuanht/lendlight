import CableCore
import XCTest

final class StreamSizeTests: XCTestCase {
    private let panel = PixelSize(width: 5120, height: 2880)

    func testStreamSizes() {
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 3200, height: 1800), panel: panel), .init(width: 3200, height: 1800))
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 5760, height: 3240), panel: panel), panel)
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 6400, height: 3600), panel: panel), panel)
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 6016, height: 3384), panel: panel), panel)
        XCTAssertEqual(StreamSize.place(.init(width: 1600, height: 1200), on: panel), .init(x: 640, y: 0, width: 3840, height: 2880))
    }

    func testSizesUpToThePanelAreSentAsDrawn() {
        for size in [PixelSize(width: 4096, height: 2304), panel] {
            XCTAssertEqual(StreamSize.toSend(drawn: size, panel: panel), size)
        }
    }

    func testShrinkingKeepsTheShapeInEvenNumbers() {
        // Too high only: 4266.7 across.
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 4800, height: 3240), panel: panel), .init(width: 4266, height: 2880))
        // Too wide only: 2133.3 high.
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 6000, height: 2500), panel: panel), .init(width: 5120, height: 2134))
    }

    func testAPictureWithThePanelsShapeFillsIt() {
        let whole = PixelRect(x: 0, y: 0, width: 5120, height: 2880)
        for size in [PixelSize(width: 3200, height: 1800), .init(width: 4096, height: 2304), panel] {
            XCTAssertEqual(StreamSize.place(size, on: panel), whole)
        }
    }

    func testAWidePictureIsCenteredBetweenTopAndBottom() {
        XCTAssertEqual(StreamSize.place(.init(width: 2560, height: 1080), on: panel), .init(x: 0, y: 360, width: 5120, height: 2160))
    }

    /// Otherwise the iMac would scale it a second time.
    func testAShrunkPictureIsPlacedPixelForPixel() {
        let sent = StreamSize.toSend(drawn: .init(width: 4800, height: 3240), panel: panel)
        XCTAssertEqual(StreamSize.place(sent, on: panel), .init(x: 427, y: 0, width: 4266, height: 2880))
    }

    func testGrownRectStaysInside() {
        let size = PixelSize(width: 100, height: 100)
        XCTAssertEqual(PixelRect(x: 0, y: 10, width: 5, height: 5).grown(by: 2, within: size),
                       PixelRect(x: 0, y: 8, width: 7, height: 9))
        XCTAssertEqual(PixelRect(x: 94, y: 95, width: 5, height: 5).grown(by: 2, within: size),
                       PixelRect(x: 92, y: 93, width: 8, height: 7))
    }

    func testGridForLargerText() {
        let grid = TileGrid(width: 3200, height: 1800)
        XCTAssertEqual(grid.columns, 50)
        XCTAssertEqual(grid.rows, 29)
        XCTAssertEqual(grid.rect(grid.count - 1).height, 8)
    }

    /// The iMac refuses a picture that is larger than its panel, also by one pixel.
    func testNeverLargerThanAPanelWithOddSides() {
        let odd = PixelSize(width: 5119, height: 2879)
        XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 5120, height: 2880), panel: odd), .init(width: 5116, height: 2878))
        XCTAssertEqual(StreamSize.toSend(drawn: odd, panel: odd), odd, "this one fits")
        for panel in [odd, .init(width: 1, height: 1), .init(width: 16384, height: 1), .init(width: 3, height: 999)] {
            for drawn in [PixelSize(width: 6400, height: 3600), .init(width: 5121, height: 2), .init(width: 2, height: 9000)] {
                let sent = StreamSize.toSend(drawn: drawn, panel: panel)
                XCTAssertTrue((1 ... panel.width).contains(sent.width) && (1 ... panel.height).contains(sent.height), "\(sent) on \(panel)")
            }
        }
    }

    // MARK: Changed areas

    func testChangedAreasStayExactWithoutShrinking() {
        for drawn in [panel, PixelSize(width: 4096, height: 2304)] {
            XCTAssertEqual(StreamSize.changed([CGRect(x: 10, y: 20, width: 30, height: 40)], drawn: drawn, sent: drawn),
                           [PixelRect(x: 10, y: 20, width: 30, height: 40)])
        }
    }

    func testChangedAreasGrowWithShrinking() {
        let drawn = PixelSize(width: 6400, height: 3600)
        XCTAssertEqual(StreamSize.changed([CGRect(x: 10.4, y: 20, width: 30, height: 40)], drawn: drawn, sent: panel),
                       [PixelRect(x: 8, y: 18, width: 35, height: 44)], "outward to whole pixels, then 2 more")
        XCTAssertEqual(StreamSize.changed([CGRect(x: 0, y: 0, width: 5120, height: 2880)], drawn: drawn, sent: panel),
                       [PixelRect(x: 0, y: 0, width: 5120, height: 2880)])
    }

    func testChangedAreasWithoutPixelsAreLeftOut() {
        let drawn = PixelSize(width: 6400, height: 3600)
        XCTAssertEqual(StreamSize.changed([.zero, CGRect(x: 6000, y: 0, width: 9, height: 9), .null], drawn: drawn, sent: panel), [])
    }
}
