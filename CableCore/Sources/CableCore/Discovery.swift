import dnssd
import Foundation
import Network

/// What the iMac says about itself in the TXT record of its Bonjour service. Anybody on the cable can
/// announce anything, so only the handshake shows who it is.
public struct Announcement: Equatable, Sendable {
    /// `busy` while another Mac has the screen, or while the user is asked about one.
    public enum State: String, Sendable { case ready, busy }

    public let id: String
    public let state: State

    public init(id: String, state: State) {
        self.id = id
        self.state = state
    }

    /// Doesn't look at the version, so that an iMac with a newer one is found and the handshake can say so.
    public init?(_ record: NWTXTRecord) {
        guard let id = record["id"], id.utf8.count == 16, id.utf8.allSatisfy(Set("0123456789abcdef".utf8).contains),
              let state = record["state"].flatMap(State.init) else { return nil }
        self.init(id: id, state: state)
    }

    public var record: NWTXTRecord {
        NWTXTRecord(["v": "1", "id": id, "state": state.rawValue])
    }
}

/// Why this computer can't look for the other one, or be found by it.
public enum SearchProblem: Sendable {
    /// The user has to allow the app under Local Network in System Settings.
    case localNetworkRefused

    /// From a browser or a listener that waits or failed. Returns nil for any other error.
    public init?(_ error: NWError) {
        guard case .dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)) = error else { return nil }
        self = .localNetworkRefused
    }

    /// From a connection to an address. One to a Bonjour service never shows this in its own path.
    public init?(_ path: NWPath?) {
        guard let path, path.status != .satisfied, path.unsatisfiedReason == .localNetworkDenied else { return nil }
        self = .localNetworkRefused
    }
}

/// Bonjour can still list an entry whose iMac is gone or has another name now. Nothing marks it, so
/// one that failed goes behind the others.
public struct EntryOrder<Entry: Hashable> {
    private var failures: [Entry: Int] = [:]
    private var count = 0

    public init() {}

    public mutating func failed(_ entry: Entry) {
        count += 1
        failures[entry] = count
    }

    /// Forgets the failures of all other entries.
    public mutating func keep(_ entries: Set<Entry>) {
        failures = failures.filter { entries.contains($0.key) }
    }

    /// Otherwise keeps the order.
    public func sorted(_ entries: [Entry]) -> [Entry] {
        entries.enumerated()
            .sorted { (failures[$0.element] ?? 0, $0.offset) < (failures[$1.element] ?? 0, $1.offset) }
            .map(\.element)
    }
}
