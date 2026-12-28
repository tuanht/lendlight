import XCTest
import CableCore

final class FrameOrderTests: XCTestCase {
    private let panel = PixelSize(width: 256, height: 128)

    /// Tiles of a picture with 4 x 1 tiles, unless another height is given.
    private func packet(_ number: UInt32, _ tiles: [UInt32], keyframe: Bool = false, continues: Bool = false,
                        format: PixelFormat = .nv12, captureNanos: UInt64 = 5, width: Int = 256, height: Int = 64) -> FramePacket {
        FramePacket(number: number, captureNanos: captureNanos, width: width, height: height, format: format,
                    isKeyframe: keyframe, continues: continues,
                    tiles: tiles.map { EncodedTile(index: $0, bytes: Data([1]), isCompressed: true) })
    }

    /// After a whole first frame with number 1.
    private func started() throws -> FrameOrder {
        var order = FrameOrder(panel: panel)
        try order.accept(packet(1, [0, 1, 2, 3], keyframe: true))
        return order
    }

    private func assertRefused(_ packets: [FramePacket], _ name: String, line: UInt = #line) throws {
        var order = try started()
        for packet in packets.dropLast() { try order.accept(packet) }
        XCTAssertThrowsError(try order.accept(packets.last!), name, line: line) {
            XCTAssertEqual($0 as? WireError, .malformed, name, line: line)
        }
    }

    func testFramesInOneMessage() throws {
        var order = try started()
        XCTAssertTrue(order.isComplete)
        try order.accept(packet(2, [1]))
        try order.accept(packet(7, []))
        XCTAssertTrue(order.isComplete)
    }

    func testFrameInParts() throws {
        var order = FrameOrder(panel: panel)
        try order.accept(packet(1, [0, 1], keyframe: true, continues: true))
        XCTAssertFalse(order.isComplete)
        try order.accept(packet(1, [2, 3], keyframe: true, continues: true))
        XCTAssertFalse(order.isComplete)
        try order.accept(packet(1, [], keyframe: true))
        XCTAssertTrue(order.isComplete)
        try order.accept(packet(2, [3], continues: true))
        try order.accept(packet(2, []))
        XCTAssertTrue(order.isComplete)
    }

    func testFirstFrameHasToBeAKeyframe() {
        var order = FrameOrder(panel: panel)
        XCTAssertThrowsError(try order.accept(packet(1, [0, 1, 2, 3])))
        var zero = FrameOrder(panel: panel)
        XCTAssertThrowsError(try zero.accept(packet(0, [0, 1, 2, 3], keyframe: true)), "numbers start at 1")
    }

    func testKeyframeHoldsEveryTile() throws {
        try assertRefused([packet(2, [0, 1, 3], keyframe: true)], "a tile is missing")
        try assertRefused([packet(2, [0, 1], keyframe: true, continues: true), packet(2, [3], keyframe: true)], "in parts too")
    }

    func testNumbersRise() throws {
        try assertRefused([packet(1, [0])], "the same number")
        try assertRefused([packet(3, [0]), packet(2, [0])], "a lower number")
    }

    func testPartsHaveToMatch() throws {
        let first = packet(2, [0, 1], continues: true)
        try assertRefused([first, packet(3, [2])], "another frame before the end of this one")
        try assertRefused([first, packet(2, [1])], "a tile again")
        try assertRefused([first, packet(2, [2], format: .bgr24)], "another format")
        try assertRefused([first, packet(2, [2], keyframe: true)], "a keyframe only in part")
        try assertRefused([first, packet(2, [2], captureNanos: 6)], "another time")
        try assertRefused([first, packet(2, [2], height: 65)], "another size")
    }

    /// Without tiles, a frame in parts would never have to end.
    func testOnlyTheLastPartMayBeEmpty() throws {
        try assertRefused([packet(2, [], continues: true)], "an empty part")
    }

    // MARK: Another size

    func testAKeyframeMayChangeTheSize() throws {
        var order = try started()
        try order.accept(packet(2, [0], keyframe: true, continues: true, width: 64, height: 128))
        try order.accept(packet(2, [1], keyframe: true, width: 64, height: 128))
        XCTAssertTrue(order.isComplete)
        try order.accept(packet(3, [1], width: 64, height: 128))
        XCTAssertThrowsError(try order.accept(packet(4, [1])), "the old size again")
    }

    func testOnlyAKeyframeMayChangeTheSize() throws {
        try assertRefused([packet(2, [0], height: 128)], "a larger one")
        try assertRefused([packet(2, [0], width: 128)], "a smaller one")
    }

    func testNothingLargerThanThePanel() throws {
        try assertRefused([packet(2, [0, 1, 2, 3, 4], keyframe: true, width: 257)], "too wide")
        try assertRefused([packet(2, Array(0 ..< 12), keyframe: true, height: 129)], "too high")
        var order = FrameOrder(panel: panel)
        XCTAssertThrowsError(try order.accept(packet(1, [0, 1, 2, 3, 4], keyframe: true, width: 257)), "the first frame too")
    }
}
