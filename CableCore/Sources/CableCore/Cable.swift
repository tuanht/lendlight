import Foundation
import Network

/// A direct cable that both sides listen and connect on.
public struct Cable: Sendable {
    public static let serviceType = "_lendlight._tcp"
    /// Only for tests over loopback, which go without Bonjour: it may ask for the Local Network permission.
    public static let loopbackPort: NWEndpoint.Port = 47_613

    public let name: String
    public let interface: NWInterface

    public init(name: String, interface: NWInterface) {
        self.name = name
        self.interface = interface
    }

    /// Every direct cable, the Thunderbolt one first. Wi-Fi is refused by its type as well, not only by its
    /// addresses and name.
    public static func all(loopback: Bool) -> [Cable] {
        let candidates = loopback
            ? [InterfaceInfo(name: "lo0", isUp: true, addresses: ["fe80::1"])]
            : DirectCable.current()
        return candidates.compactMap { candidate in
            guard let interface = DirectCable.networkInterface(for: candidate), interface.type != .wifi else { return nil }
            return Cable(name: candidate.name, interface: interface)
        }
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

/// Looks for direct cables when the network changes, and once a second, because macOS doesn't report
/// every link-local address, and a listener or browser that failed needs another try.
///
/// Looking can take longer than a refresh lasts, so it has a queue of its own.
public final class CableWatch {
    private let monitor = NWPathMonitor()
    private let timer: DispatchSourceTimer
    /// Only used on the queue of `check`.
    private var isCancelled = false

    /// Calls `check` on `queue` with what `look` found, also when nothing changed.
    public init(queue: DispatchQueue, look: @escaping () -> [Cable], check: @escaping ([Cable]) -> Void) {
        let looking = DispatchQueue(label: "dev.lendlight.cables", qos: .utility)
        timer = DispatchSource.makeTimerSource(queue: looking)
        let update = { [weak self] in
            let cables = look()
            queue.async {
                guard let self, !self.isCancelled else { return }
                check(cables)
            }
        }
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler(handler: update)
        timer.resume()
        monitor.pathUpdateHandler = { _ in update() }
        monitor.start(queue: looking)
    }

    /// Call it on the queue of `check`, which isn't called any more then.
    public func cancel() {
        isCancelled = true
        timer.cancel()
        monitor.cancel()
    }
}
