import CableCore
import Foundation
import Network
import os

/// An iMac on a direct cable that runs Lendlight Display.
struct FoundReceiver: Identifiable, Equatable {
    /// The start of the hash of its key, as it announces it. The handshake shows whether that is true.
    let id: String
    /// As the other computer sent it.
    let name: String
    /// `ready` or `busy`.
    let state: String
    let endpoint: NWEndpoint
    let interface: NWInterface
}

/// Looks for iMacs on every direct cable, from `start` to `stop`. Everything can be used on any thread.
final class ReceiverBrowser: @unchecked Sendable {
    /// What is known now.
    struct Findings {
        /// Those that failed last come last. At most one for each `id`.
        var receivers: [FoundReceiver] = []
        var problem: SearchProblem?
        /// Nil until the first look.
        var cables: [Cable]?
    }

    /// Called on a queue of the browser when something may have changed.
    var onChange: ((Findings) -> Void)?
    var findings: Findings { published.withLockUnchecked { $0 } }

    private struct Entry: Hashable {
        let endpoint: NWEndpoint
        let interface: NWInterface
    }
    private struct Search {
        let cable: Cable
        let browser: NWBrowser
        var results: [Entry: FoundReceiver] = [:]
    }

    private let loopback: Bool
    private let queue = DispatchQueue(label: "dev.lendlight.sender.browser")
    private let published = OSAllocatedUnfairLock(uncheckedState: Findings())

    // Only used on `queue`.
    private var watch: CableWatch?
    private var cables: [Cable] = []
    /// By the name of the interface.
    private var searches: [String: Search] = [:]
    private var order = EntryOrder<Entry>()
    /// Bonjour can still find the iMac while macOS refuses the connection to it.
    private var connectionProblem: (entry: Entry, problem: SearchProblem)?
    private var problems = SearchProblems()

    init(loopback: Bool) {
        self.loopback = loopback
    }

    func start() {
        queue.async { [self] in
            watch = CableWatch(queue: queue) { [loopback] in Cable.all(loopback: loopback) } check: { [weak self] in self?.follow($0) }
        }
    }

    func stop() {
        queue.async { [self] in
            watch?.cancel()
            searches.values.forEach { $0.browser.cancel() }
            searches = [:]
        }
    }

    /// Bonjour lists some entries longer than their iMac is there, so another one goes first next time.
    func failed(_ receiver: FoundReceiver) {
        queue.async { [self] in
            order.failed(Entry(endpoint: receiver.endpoint, interface: receiver.interface))
            publish()
        }
    }

    /// Tell it how each connection went. Nil means that macOS let it through.
    func connected(to receiver: FoundReceiver, with problem: SearchProblem?) {
        queue.async { [self] in
            connectionProblem = problem.map { (Entry(endpoint: receiver.endpoint, interface: receiver.interface), $0) }
            publish()
        }
    }

    private func follow(_ found: [Cable]) {
        let isSame = found.map(\.interface) == cables.map(\.interface)
        cables = found
        for (name, search) in searches where !found.contains(where: { $0.interface == search.cable.interface }) {
            search.browser.cancel()
            searches[name] = nil
        }
        // Loopback goes without Bonjour, which may ask for the Local Network permission.
        if !loopback {
            for cable in found where searches[cable.name] == nil { browse(on: cable) }
        }
        problems.keep(Set(found.map(\.name)))
        if !isSame { publish() }
    }

    private func browse(on cable: Cable) {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Cable.serviceType, domain: nil), using: cable.parameters)
        searches[cable.name] = Search(cable: cable, browser: browser)
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            guard let self, let browser, self.searches[cable.name]?.browser === browser else { return }
            self.searches[cable.name]?.results = Dictionary(
                results.compactMap { Self.receiver($0, on: cable) }) { first, _ in first }
            self.publish()
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, let browser, self.searches[cable.name]?.browser === browser else { return }
            switch state {
            case .ready:
                self.problems.ready(on: cable.name)
            case .waiting(let error):
                log("waiting to look on \(cable.name): \(error)")
                self.problems.report(error, on: cable.name)
            case .failed(let error):
                log("looking on \(cable.name) failed: \(error)")
                browser.cancel()
                // `follow` makes a new one within a second.
                self.searches[cable.name] = nil
                self.problems.report(error, on: cable.name)
            default:
                return
            }
            self.publish()
        }
        browser.start(queue: queue)
    }

    private static func receiver(_ result: NWBrowser.Result, on cable: Cable) -> (Entry, FoundReceiver)? {
        guard result.interfaces.contains(cable.interface), case .service(let name, _, _, _) = result.endpoint,
              case .bonjour(let record) = result.metadata, let announcement = Announcement(record) else { return nil }
        return (Entry(endpoint: result.endpoint, interface: cable.interface),
                FoundReceiver(id: announcement.id, name: name, state: announcement.state.rawValue,
                              endpoint: result.endpoint, interface: cable.interface))
    }

    private func publish() {
        var receivers: [FoundReceiver] = []
        if loopback {
            receivers = cables.map {
                FoundReceiver(id: "loopback", name: "Loopback", state: Announcement.State.ready.rawValue,
                              endpoint: .hostPort(host: "fe80::1%lo0", port: Cable.loopbackPort), interface: $0.interface)
            }
        } else {
            var found: [Entry: FoundReceiver] = [:]
            for search in searches.values { found.merge(search.results) { first, _ in first } }
            order.keep(Set(found.keys))
            receivers = order.chosen(cables.map { cable in searches[cable.name].map { Array($0.results.keys) } ?? [] }) {
                "\($0.endpoint)"
            } id: {
                found[$0]!.id
            } isReady: {
                found[$0]!.state == Announcement.State.ready.rawValue
            }.map { found[$0]! }
            if let connectionProblem, found[connectionProblem.entry] == nil { self.connectionProblem = nil }
        }
        let findings = Findings(receivers: receivers,
                                problem: problems.current ?? connectionProblem?.problem,
                                cables: cables)
        published.withLockUnchecked { $0 = findings }
        onChange?(findings)
    }
}
