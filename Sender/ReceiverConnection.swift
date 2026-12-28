import CableCore
import dnssd
import Foundation
import Network

/// Opens connections to a `FoundReceiver`. The calls wait, so they are not for the main thread.
enum ReceiverConnection {
    enum Failure: Error {
        /// The entry in Bonjour leads nowhere.
        case noAddress
        case refusedByMacOS(SearchProblem)
        /// `wasLetThrough` says that macOS had nothing against the connection.
        case failed(String, wasLetThrough: Bool)
    }

    private static let resolvePatience: TimeInterval = 2
    /// macOS can leave a connection in `preparing` forever without an error.
    private static let connectPatience: TimeInterval = 3

    /// Returns a connection that is ready and uses the cable of `receiver`.
    ///
    /// It resolves the service itself and connects to the address. When macOS refuses the local network,
    /// only a connection to an address says so. One to the service has a satisfied path and waits forever.
    static func open(to receiver: FoundReceiver, on queue: DispatchQueue) throws -> NWConnection {
        let cable = Cable(name: receiver.interface.name, interface: receiver.interface)
        var last = Failure.noAddress
        for endpoint in try addresses(of: receiver) {
            do {
                return try open(endpoint, over: cable, on: queue)
            } catch let failure as Failure {
                if case .refusedByMacOS = failure { throw failure }
                last = failure
            }
        }
        throw last
    }

    private static func open(_ endpoint: NWEndpoint, over cable: Cable, on queue: DispatchQueue) throws -> NWConnection {
        let connection = NWConnection(to: endpoint, using: cable.parameters)
        let isDone = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .waiting: isDone.signal()
            default: break
            }
        }
        connection.pathUpdateHandler = { if SearchProblem($0) != nil { isDone.signal() } }
        connection.start(queue: queue)
        _ = isDone.wait(timeout: .now() + connectPatience)
        connection.pathUpdateHandler = nil
        if connection.state == .ready, cable.carries(connection) { return connection }
        let state = connection.state, path = connection.currentPath, problem = SearchProblem(path)
        connection.cancel()
        throw problem.map(Failure.refusedByMacOS) ?? .failed("\(endpoint): \(state)", wasLetThrough: path?.status == .satisfied)
    }

    private static func addresses(of receiver: FoundReceiver) throws -> [NWEndpoint] {
        guard case .service(let name, let type, let domain, _) = receiver.endpoint else { return [receiver.endpoint] }
        let lookup = Lookup(interface: receiver.interface)
        lookup.start(name: name, type: type, domain: domain)
        _ = lookup.isDone.wait(timeout: .now() + resolvePatience)
        return try lookup.stop()
    }
}

/// Finds the addresses of one Bonjour service on one interface.
private final class Lookup {
    let isDone = DispatchSemaphore(value: 0)

    private let interface: NWInterface
    private let queue = DispatchQueue(label: "dev.lendlight.sender.lookup")
    // Only used on `queue`.
    private var services: [DNSServiceRef] = []
    private var port = NWEndpoint.Port.any
    private var found: [NWEndpoint] = []
    private var problem: SearchProblem?

    init(interface: NWInterface) {
        self.interface = interface
    }

    func start(name: String, type: String, domain: String) {
        queue.async { [self] in
            var service: DNSServiceRef?
            let status = DNSServiceResolve(&service, 0, UInt32(interface.index), name, type, domain, { _, _, _, error, _, host, port, _, _, context in
                Lookup.from(context).resolved(error, host: host, port: UInt16(bigEndian: port))
            }, Unmanaged.passUnretained(self).toOpaque())
            run(service, status)
        }
    }

    /// Call it once. No callback comes after it.
    func stop() throws -> [NWEndpoint] {
        try queue.sync {
            services.forEach(DNSServiceRefDeallocate)
            services = []
            if found.isEmpty, let problem { throw ReceiverConnection.Failure.refusedByMacOS(problem) }
            return found
        }
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> Lookup {
        Unmanaged<Lookup>.fromOpaque(context!).takeUnretainedValue()
    }

    private func run(_ service: DNSServiceRef?, _ status: DNSServiceErrorType) {
        guard status == kDNSServiceErr_NoError, let service else { return fail(status) }
        services.append(service)
        DNSServiceSetDispatchQueue(service, queue)
    }

    private func fail(_ status: DNSServiceErrorType) {
        problem = SearchProblem(.dns(status)) ?? problem
        isDone.signal()
    }

    private func resolved(_ error: DNSServiceErrorType, host: UnsafePointer<CChar>?, port: UInt16) {
        guard error == kDNSServiceErr_NoError, let host, let port = NWEndpoint.Port(rawValue: port) else { return fail(error) }
        // It can be called again, for example when the port changed.
        guard services.count == 1 else { return }
        self.port = port
        var service: DNSServiceRef?
        let status = DNSServiceGetAddrInfo(&service, 0, UInt32(interface.index), 0, host, { _, flags, _, error, _, address, _, context in
            Lookup.from(context).add(error, address, isLast: flags & kDNSServiceFlagsMoreComing == 0)
        }, Unmanaged.passUnretained(self).toOpaque())
        run(service, status)
    }

    private func add(_ error: DNSServiceErrorType, _ address: UnsafePointer<sockaddr>?, isLast: Bool) {
        // The host may have only one kind of address, and then the other kind is an error.
        if error == kDNSServiceErr_NoError, let host = address.flatMap(linkLocal) {
            found.append(.hostPort(host: host, port: port))
        } else if let refused = SearchProblem(.dns(error)) {
            problem = refused
        }
        if isLast, !found.isEmpty || problem != nil { isDone.signal() }
    }

    /// Nil for any other address, because a direct cable has only link-local ones.
    private func linkLocal(_ address: UnsafePointer<sockaddr>) -> NWEndpoint.Host? {
        let raw = UnsafeRawPointer(address)
        switch Int32(address.pointee.sa_family) {
        case AF_INET6:
            let bytes = withUnsafeBytes(of: raw.loadUnaligned(as: sockaddr_in6.self).sin6_addr) { Data($0) }
            guard let ip = IPv6Address(bytes, interface), ip.isLinkLocal else { return nil }
            return .ipv6(ip)
        case AF_INET:
            let bytes = withUnsafeBytes(of: raw.loadUnaligned(as: sockaddr_in.self).sin_addr) { Data($0) }
            guard let ip = IPv4Address(bytes, interface), ip.isLinkLocal else { return nil }
            return .ipv4(ip)
        default:
            return nil
        }
    }
}
