import CableCore
import XCTest

final class ProcessArgumentsTests: XCTestCase {
    private func block(count: Int32, _ text: String) -> Data {
        withUnsafeBytes(of: count) { Data($0) } + Data(text.utf8)
    }

    func testReadsOnlyTheArguments() {
        let data = block(count: 3, "/Apps/A b.app/A b\0\0\0\0\0A b\0--window\0\0HOME=/Users/a\0")
        XCTAssertEqual(ProcessArguments.parse(data), ["A b", "--window", ""])
    }

    func testBadData() {
        XCTAssertNil(ProcessArguments.parse(Data()))
        XCTAssertNil(ProcessArguments.parse(Data([1, 0])))
        XCTAssertNil(ProcessArguments.parse(block(count: 2, "/a\0\0a\0")))
        XCTAssertNil(ProcessArguments.parse(block(count: -1, "/a\0\0a\0")))
    }

    func testOwnArguments() {
        XCTAssertEqual(ProcessArguments.of(getpid()), CommandLine.arguments)
        XCTAssertNil(ProcessArguments.of(-1))
    }
}
