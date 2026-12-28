// The same channel over plain BSD sockets, to tell the cable's limit from Network.framework's.
import Darwin
import Foundation
import Network

private func systemError(_ what: String) -> Failure {
    let reason = errno == EAGAIN ? "stalled for \(stallTimeout) s" : String(cString: strerror(errno))
    return Failure("\(what): \(reason)")
}

private func setOption(_ descriptor: Int32, _ level: Int32, _ name: Int32, _ value: Int32) throws {
    var value = value
    guard setsockopt(descriptor, level, name, &value, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
        throw systemError("setsockopt")
    }
}

/// Ties a socket to one interface, whatever the routing table says.
private func bindToInterface(_ descriptor: Int32, family: Int32, index: UInt32) throws {
    if family == AF_INET {
        try setOption(descriptor, IPPROTO_IP, IP_BOUND_IF, Int32(index))
    } else {
        try setOption(descriptor, IPPROTO_IPV6, IPV6_BOUND_IF, Int32(index))
    }
}

private func interfaceIndex(_ name: String) throws -> UInt32 {
    let index = if_nametoindex(name)
    guard index != 0 else { throw Failure("no interface named \(name)") }
    return index
}

final class SocketChannel: Channel {
    private let descriptor: Int32
    private var buffer = [UInt8]()

    init(descriptor: Int32) throws {
        self.descriptor = descriptor
        var timeout = timeval(tv_sec: stallTimeout, tv_usec: 0)
        for name in [SO_RCVTIMEO, SO_SNDTIMEO] {
            guard setsockopt(descriptor, SOL_SOCKET, name, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
                throw systemError("setsockopt")
            }
        }
        try setOption(descriptor, SOL_SOCKET, SO_NOSIGPIPE, 1)
        try setOption(descriptor, IPPROTO_TCP, TCP_NODELAY, 1)
    }

    deinit {
        Darwin.close(descriptor)
    }

    static func connect(to endpoint: NWEndpoint, interface: String) throws -> SocketChannel {
        guard case let .hostPort(host, port) = endpoint else { throw Failure("no address for \(endpoint)") }
        let index = try interfaceIndex(interface)
        switch host {
        case .ipv4(let ip):
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.rawValue.bigEndian
            withUnsafeMutableBytes(of: &address.sin_addr) { $0.copyBytes(from: ip.rawValue) }
            return try connect(AF_INET, &address, index: index)
        case .ipv6(let ip):
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.rawValue.bigEndian
            address.sin6_scope_id = ip.isLinkLocal ? index : 0
            withUnsafeMutableBytes(of: &address.sin6_addr) { $0.copyBytes(from: ip.rawValue) }
            return try connect(AF_INET6, &address, index: index)
        default:
            throw Failure("no address for \(endpoint)")
        }
    }

    private static func connect<Address>(_ family: Int32, _ address: inout Address, index: UInt32) throws -> SocketChannel {
        let descriptor = socket(family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw systemError("socket") }
        let channel = try SocketChannel(descriptor: descriptor)
        try bindToInterface(descriptor, family: family, index: index)
        // Non-blocking for the connect alone, so that it can be timed out.
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<Address>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw systemError("connect") }
            var state = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            guard poll(&state, 1, Int32(stallTimeout * 1000)) > 0 else { throw Failure("connect: timed out") }
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &size)
            guard error == 0 else { throw Failure("connect: \(String(cString: strerror(error)))") }
        }
        _ = fcntl(descriptor, F_SETFL, flags)
        return channel
    }

    var localInterface: String? {
        var storage = sockaddr_storage()
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let found = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &size) == 0
                    && getnameinfo($0, size, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            }
        }
        return found ? interfaceName(holding: String(cString: host)) : nil
    }

    func send(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.send(descriptor, bytes.baseAddress! + sent, bytes.count - sent, 0)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw systemError("send failed")
                }
                sent += count
            }
        }
    }

    func flush() throws {}

    func finishSending() throws {
        guard shutdown(descriptor, SHUT_WR) == 0 else { throw systemError("shutdown") }
    }

    func receive(max: Int, into: ((UnsafeRawBufferPointer) -> Void)?) throws -> Int {
        if buffer.count < max { buffer = [UInt8](repeating: 0, count: max) }
        while true {
            let count = buffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, max, 0) }
            if count < 0 {
                if errno == EINTR { continue }
                throw systemError("receive failed")
            }
            if count > 0, let into {
                buffer.withUnsafeBytes { into(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            }
            return count
        }
    }

    // The descriptor closes with the object, so no thread can be left using a reused number.
    func close() {
        shutdown(descriptor, SHUT_RDWR)
    }
}

/// `address` may carry a `%interface` scope, which then is the answer.
func interfaceName(holding address: String) -> String? {
    // The listener takes IPv4 on an IPv6 socket, which writes the address this way.
    let address = address.hasPrefix("::ffff:") ? String(address.dropFirst(7)) : address
    let parts = address.split(separator: "%")
    if parts.count == 2 { return String(parts[1]) }
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
        guard let entry = entry?.pointee, let socketAddress = entry.ifa_addr else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(socketAddress, socklen_t(socketAddress.pointee.sa_len),
                          &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
        if String(cString: host).split(separator: "%").first.map(String.init) == address {
            return String(cString: entry.ifa_name)
        }
    }
    return nil
}

/// Accepts connections that arrive on one interface only.
final class SocketListener {
    private let descriptor: Int32
    let port: UInt16

    init(interface: String) throws {
        let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw systemError("socket") }
        // Also takes IPv4, for a cable that has only 169.254 addresses on the other side.
        try setOption(descriptor, IPPROTO_IPV6, IPV6_V6ONLY, 0)
        try bindToInterface(descriptor, family: AF_INET6, index: interfaceIndex(interface))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        var size = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let listening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, size) == 0
                    && listen(descriptor, 16) == 0
                    && getsockname(descriptor, $0, &size) == 0
            }
        }
        guard listening else { throw systemError("listen") }
        self.descriptor = descriptor
        port = UInt16(bigEndian: address.sin6_port)
    }

    /// Returns the bare descriptor: setting it up can fail for a client that is already gone,
    /// which must not end the listener.
    func accept() throws -> Int32 {
        while true {
            let client = Darwin.accept(descriptor, nil, nil)
            if client >= 0 { return client }
            if errno != EINTR && errno != ECONNABORTED { throw systemError("accept") }
        }
    }
}
