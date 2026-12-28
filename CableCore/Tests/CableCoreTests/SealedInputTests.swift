@testable import CableCore
import CryptoKit
import XCTest

final class SealedInputTests: XCTestCase {
    private static let toIMac = SymmetricKey(size: .bits256), toMac = SymmetricKey(size: .bits256)
    private var mac = SealedInput(sendKey: SealedInputTests.toIMac, receiveKey: SealedInputTests.toMac)
    private var iMac = SealedInput(sendKey: SealedInputTests.toMac, receiveKey: SealedInputTests.toIMac)

    private func packet(_ sequence: UInt32) -> InputPacket {
        InputPacket(sequence: sequence, nanos: 7, event: .key(usage: 0x070004, isDown: true, isRepeat: false))
    }

    func testSealedPacketOpensOnce() throws {
        let sealed = try mac.seal(packet(1))
        XCTAssertEqual(try iMac.open(sealed), packet(1))
        assertRefused(sealed)
        XCTAssertEqual(try iMac.open(mac.seal(packet(2))), packet(2), "a refusal changes nothing")
    }

    func testBothDirectionsAtOnce() throws {
        for sequence in 1 ... 3 as ClosedRange<UInt32> {
            XCTAssertEqual(try iMac.open(mac.seal(packet(sequence))), packet(sequence))
            XCTAssertEqual(try mac.open(iMac.seal(packet(sequence))), packet(sequence))
        }
    }

    func testChangedOrSkippedPacketIsRefused() throws {
        let first = try mac.seal(packet(1)), second = try mac.seal(packet(2)), third = try mac.seal(packet(3))
        for index in first.indices {
            var changed = first
            changed[index] ^= 1
            assertRefused(changed, "byte \(index)")
        }
        XCTAssertEqual(try iMac.open(first), packet(1))
        assertRefused(third)
        XCTAssertEqual(try iMac.open(second), packet(2))
        XCTAssertEqual(try iMac.open(third), packet(3))
        assertRefused(first)
    }

    func testWrongDirectionKeyIsRefused() throws {
        let sealed = try mac.seal(packet(1))
        // Sent back to the one that made it.
        XCTAssertThrowsError(try mac.open(sealed)) { XCTAssertEqual($0 as? WireError, .malformed) }
        XCTAssertEqual(try iMac.open(sealed), packet(1))
    }

    func testWrongSizesAreRefused() throws {
        let sealed = try mac.seal(packet(1))
        for count in 0 ..< sealed.count { assertRefused(sealed.prefix(count), "\(count) bytes") }
        for data in [sealed + [0], Data(count: 28), Data(count: 256), Data(count: 257), Data(count: 100_000)] { assertRefused(data) }
        XCTAssertEqual(try iMac.open(sealed), packet(1))
    }

    /// An approved Mac can be broken too.
    func testASealedPacketThatIsMalformedIsRefused() throws {
        assertRefused(try mac.seal(InputPacket(sequence: 1, nanos: 7, event: .move(dx: .nan, dy: 0))))
        // Still waiting for the first one.
        var again = SealedInput(sendKey: Self.toIMac, receiveKey: Self.toMac)
        XCTAssertEqual(try iMac.open(again.seal(packet(1))), packet(1))
    }

    /// Otherwise somebody on the cable could see that a key was pressed twice.
    func testEqualPacketsAreSealedDifferently() throws {
        let sealed = try (0 ..< 100).map { _ in try mac.seal(packet(1)) }
        XCTAssertEqual(Set(sealed.map { $0.prefix(12) }).count, 100, "no nonce twice")
        XCTAssertEqual(Set(sealed.map { $0.dropFirst(12) }).count, 100)
    }

    func testLayout() throws {
        _ = try mac.seal(packet(1))
        let sealed = try mac.seal(packet(2)), plain = packet(2).encoded()
        XCTAssertEqual(sealed.count, 12 + plain.count + 16)
        XCTAssertEqual([UInt8](sealed.prefix(12)), [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: sealed), using: Self.toIMac), plain)
    }

    /// Starting again at 0 would use a nonce twice.
    func testTheCounterEndsAtItsLimit() throws {
        mac = SealedInput(sendKey: Self.toIMac, receiveKey: Self.toMac, sendCounter: .max - 1, receiveCounter: 0)
        iMac = SealedInput(sendKey: Self.toMac, receiveKey: Self.toIMac, sendCounter: 0, receiveCounter: .max - 1)
        XCTAssertEqual(try iMac.open(mac.seal(packet(1))), packet(1))
        let last = try mac.seal(packet(2))
        XCTAssertEqual(try iMac.open(last), packet(2))
        for _ in 0 ..< 2 { XCTAssertThrowsError(try mac.seal(packet(3))) }
        assertRefused(last)
        var fresh = SealedInput(sendKey: Self.toIMac, receiveKey: Self.toMac)
        assertRefused(try fresh.seal(packet(3)))
    }

    private func assertRefused(_ data: @autoclosure () throws -> Data, _ what: String = "") {
        XCTAssertThrowsError(try iMac.open(data()), what) { XCTAssertEqual($0 as? WireError, .malformed, what) }
    }
}
