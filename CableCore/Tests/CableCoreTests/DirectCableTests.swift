import XCTest
@testable import CableCore

final class DirectCableTests: XCTestCase {
    func testBridgeWithOnlyLinkLocalIsDirect() {
        XCTAssertTrue(DirectCable.isDirect(.init(name: "bridge0", isUp: true, addresses: ["169.254.10.2", "fe80::1"])))
    }

    func testRoutableAddressIsNotDirect() {
        XCTAssertFalse(DirectCable.isDirect(.init(name: "en0", isUp: true, addresses: ["192.168.1.5", "fe80::1"])))
    }

    func testDownOrEmptyIsNotDirect() {
        XCTAssertFalse(DirectCable.isDirect(.init(name: "bridge0", isUp: false, addresses: ["169.254.10.2"])))
        XCTAssertFalse(DirectCable.isDirect(.init(name: "bridge0", isUp: true, addresses: [])))
    }

    func testInternalInterfacesAreExcluded() {
        for name in ["awdl0", "llw0", "utun3", "anpi0", "lo0", "ap1"] {
            XCTAssertFalse(DirectCable.isDirect(.init(name: name, isUp: true, addresses: ["fe80::1"])), name)
        }
    }

    func testWiFiWithoutARouterIsNotDirect() {
        let wifi = InterfaceInfo(name: "en0", isUp: true, addresses: ["169.254.7.7", "fe80::1"])
        let cable = InterfaceInfo(name: "bridge0", isUp: true, addresses: ["169.254.10.2"])
        XCTAssertEqual(DirectCable.direct(in: [wifi, cable], wiFi: ["en0"]).map(\.name), ["bridge0"])
    }

    func testBridgeComesFirst() {
        let other = InterfaceInfo(name: "en7", isUp: true, addresses: ["fe80::2"])
        let cable = InterfaceInfo(name: "bridge0", isUp: true, addresses: ["fe80::1"])
        XCTAssertEqual(DirectCable.direct(in: [other, cable], wiFi: []).map(\.name), ["bridge0", "en7"])
    }

    func testInterfaceIsFoundByName() {       // every Mac has fe80::1 on lo0
        XCTAssertEqual(DirectCable.networkInterface(for: .init(name: "lo0", isUp: true, addresses: ["127.0.0.1", "fe80::1"]))?.name, "lo0")
    }
}
