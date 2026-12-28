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

/// The problems of the browsers or listeners, each by the name of its interface. One that failed is made again
/// every second, so a problem stays until one is ready.
public struct SearchProblems: Sendable {
    private var problems: [String: SearchProblem] = [:]

    public init() {}

    public var current: SearchProblem? { problems.values.first }

    /// From a browser or a listener that waits or failed. Any other error neither counts nor solves anything.
    public mutating func report(_ error: NWError, on interface: String) {
        if let problem = SearchProblem(error) { problems[interface] = problem }
    }

    public mutating func ready(on interface: String) {
        problems[interface] = nil
    }

    /// Forgets the problems of all other interfaces.
    public mutating func keep(_ interfaces: Set<String>) {
        problems = problems.filter { interfaces.contains($0.key) }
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

    /// At most one entry for each `id`. A ready one goes before a busy one, because only ready ones are tried,
    /// and so an outdated busy one would never fail. Then the one counts that failed longest ago,
    /// and then the first cable. `cables` has the entries of each cable, the fastest one first.
    public func chosen<ID: Hashable>(_ cables: [[Entry]], name: (Entry) -> String, id: (Entry) -> ID,
                                     isReady: (Entry) -> Bool) -> [Entry] {
        // Bonjour gives the entries of a cable in any order, which must not change the choice.
        let sorted = sorted(cables.flatMap { $0.sorted { name($0) < name($1) } })
        let ready = Set(sorted.filter(isReady).map(id))
        var taken: Set<ID> = []
        return sorted.filter { (isReady($0) || !ready.contains(id($0))) && taken.insert(id($0)).inserted }
    }
}
