import Darwin
import Network
import SystemConfiguration

public struct InterfaceInfo: Sendable {
    public let name: String
    public let isUp: Bool
    public let addresses: [String]

    public init(name: String, isUp: Bool, addresses: [String]) {
        self.name = name
        self.isUp = isUp
        self.addresses = addresses
    }
}

/// Finds the interfaces that a cable runs on straight to another computer.
public enum DirectCable {
    // Loopback, Apple's virtual links and the Wi-Fi access point ("ap") can carry only link-local addresses too.
    private static let internalPrefixes = ["awdl", "llw", "utun", "anpi", "lo", "ap"]

    /// A router or DHCP server would add other addresses, so only link-local ones mean a direct link.
    public static func isDirect(_ i: InterfaceInfo) -> Bool {
        i.isUp
            && !i.addresses.isEmpty
            && i.addresses.allSatisfy(isLinkLocal)
            && !internalPrefixes.contains { i.name.hasPrefix($0) }
    }

    /// Wi-Fi without a router looks like a cable by its addresses, so it is dropped by name.
    public static func direct(in all: [InterfaceInfo], wiFi: Set<String>) -> [InterfaceInfo] {
        let direct = all.filter { isDirect($0) && !wiFi.contains($0.name) }
        // The Thunderbolt cable is a bridge, so bridges go first.
        return direct.filter { $0.name.hasPrefix("bridge") } + direct.filter { !$0.name.hasPrefix("bridge") }
    }

    public static func current() -> [InterfaceInfo] {
        direct(in: allInterfaces(), wiFi: wiFiNames())
    }

    /// Network.framework has no call that makes an interface from a name,
    /// but parsing a link-local address with that name as its scope yields one.
    public static func networkInterface(for i: InterfaceInfo) -> NWInterface? {
        guard let address = i.addresses.first(where: { IPv6Address($0)?.isLinkLocal == true }) else { return nil }
        return IPv6Address("\(withoutScope(address))%\(i.name)")?.interface
    }

    static func interfaceName(holding address: String) -> String? {
        // A listener takes IPv4 on an IPv6 socket, which writes the address with this prefix.
        let address = address.hasPrefix("::ffff:") ? String(address.dropFirst(7)) : address
        return allInterfaces().first { $0.addresses.contains(withoutScope(address)) }?.name
    }

    private static func isLinkLocal(_ address: String) -> Bool {
        IPv4Address(address)?.isLinkLocal == true || IPv6Address(address)?.isLinkLocal == true
    }

    private static func withoutScope(_ address: String) -> String {
        String(address.prefix { $0 != "%" })
    }

    private static func allInterfaces() -> [InterfaceInfo] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }

        var names: [String] = []
        var up: Set<String> = []
        var addresses: [String: [String]] = [:]
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee else { continue }
            let name = String(cString: entry.ifa_name)
            if addresses[name] == nil {
                names.append(name)
                addresses[name] = []
            }
            if entry.ifa_flags & UInt32(IFF_UP) != 0 { up.insert(name) }
            if let address = ipAddress(entry.ifa_addr) { addresses[name]?.append(address) }
        }
        return names.map { InterfaceInfo(name: $0, isUp: up.contains($0), addresses: addresses[$0] ?? []) }
    }

    private static func ipAddress(_ socketAddress: UnsafeMutablePointer<sockaddr>?) -> String? {
        guard let socketAddress,
              [AF_INET, AF_INET6].contains(Int32(socketAddress.pointee.sa_family)) else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(socketAddress, socklen_t(socketAddress.pointee.sa_len),
                          &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return withoutScope(String(cString: host))
    }

    private static func wiFiNames() -> Set<String> {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        return Set(interfaces
            .filter { SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeIEEE80211 }
            .compactMap { SCNetworkInterfaceGetBSDName($0) as String? })
    }
}
