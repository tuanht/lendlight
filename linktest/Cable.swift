import CableCore
import Network

struct Cable {
    let name: String
    let interface: NWInterface

    /// A second check behind binding to the interface, which lets some traffic through (::1, for one).
    func confirm(_ channel: Channel) throws {
        let used = channel.localInterface
        guard used == name else {
            throw Failure("the connection uses \(used ?? "Wi-Fi or an unknown interface"), not \(name)")
        }
    }

    /// The first direct cable. Wi-Fi is refused by its type as well, not only by its addresses and name.
    static func find(loopback: Bool) throws -> Cable {
        let candidates = loopback
            ? [InterfaceInfo(name: "lo0", isUp: true, addresses: ["fe80::1"])]
            : DirectCable.current()
        for candidate in candidates {
            guard let interface = DirectCable.networkInterface(for: candidate) else { continue }
            if interface.type == .wifi {
                print("refused \(candidate.name): it is Wi-Fi")
                continue
            }
            return Cable(name: candidate.name, interface: interface)
        }
        throw Failure("no direct cable found (is the Thunderbolt cable plugged in at both ends?)")
    }
}
