import Foundation
import Network

/// A direct cable that both sides listen and connect on.
public struct Cable: Sendable {
    public static let serviceType = "_lendlight._tcp"
    /// Only for tests over loopback, which go without Bonjour: it may ask for the Local Network permission.
    public static let loopbackPort: NWEndpoint.Port = 47_613

    public let name: String
    public let interface: NWInterface

    /// The first direct cable. Wi-Fi is refused by its type as well, not only by its addresses and name.
    public static func find(loopback: Bool) -> Cable? {
        let candidates = loopback
            ? [InterfaceInfo(name: "lo0", isUp: true, addresses: ["fe80::1"])]
            : DirectCable.current()
        for candidate in candidates {
            guard let interface = DirectCable.networkInterface(for: candidate), interface.type != .wifi else { continue }
            return Cable(name: candidate.name, interface: interface)
        }
        return nil
    }

    /// For listeners, browsers and connections. A side that is gone without a word is noticed after about 3 seconds.
    public var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 1
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 2
        tcp.connectionDropTime = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredInterface = interface
        parameters.prohibitedInterfaceTypes = [.wifi]
        return parameters
    }

    /// Whether a connection that is ready really uses this cable. `requiredInterface` alone lets
    /// some other traffic through, for example over ::1.
    public func carries(_ connection: NWConnection) -> Bool {
        guard let path = connection.currentPath, !path.usesInterfaceType(.wifi),
              case let .hostPort(host, _) = path.localEndpoint else { return false }
        switch host {
        case .ipv4(let ip): return (ip.interface?.name ?? DirectCable.interfaceName(holding: "\(ip)")) == name
        case .ipv6(let ip): return (ip.interface?.name ?? DirectCable.interfaceName(holding: "\(ip)")) == name
        default: return false
        }
    }
}
