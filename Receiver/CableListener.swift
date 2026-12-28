import CableCore
import Network

/// Announces this iMac on every direct cable and takes the connections there. Use it on `queue` only.
final class CableListener {
    /// Shown to every Mac on a cable.
    var isBusy = false {
        didSet { if isBusy != oldValue { entries.values.forEach { announce($0.listener) } } }
    }
    var onConnection: ((NWConnection, Cable) -> Void)?
    /// Whether there is a cable. Called about once a second.
    var onLook: ((Bool) -> Void)?
    /// Nil when it is solved.
    var onProblem: ((SearchProblem?) -> Void)?

    private struct Entry {
        let cable: Cable
        let listener: NWListener
    }

    private let id: String
    private let loopback: Bool
    private let queue: DispatchQueue
    /// By the name of the interface.
    private var entries: [String: Entry] = [:]
    private var problems = SearchProblems()
    private var published: SearchProblem?
    private var watch: CableWatch?
    private var lastStatus = ""

    /// `id` is `Identity.id(of:)` of this iMac.
    init(id: String, loopback: Bool, queue: DispatchQueue) {
        self.id = id
        self.loopback = loopback
        self.queue = queue
    }

    func start() {
        watch = CableWatch(queue: queue) { [loopback] in Cable.all(loopback: loopback) } check: { [weak self] in self?.follow($0) }
    }

    /// Takes the name off the network.
    func stop() {
        watch?.cancel()
        entries.values.forEach { $0.listener.cancel() }
        entries = [:]
    }

    /// Cables come and go, and each time the interface can be another one.
    private func follow(_ cables: [Cable]) {
        for (name, entry) in entries where !cables.contains(where: { $0.interface == entry.cable.interface }) {
            log("\(name) is gone")
            entry.listener.cancel()
            entries[name] = nil
        }
        if cables.isEmpty { report("no direct cable found, still looking") }
        for cable in cables where entries[cable.name] == nil { listen(on: cable) }
        problems.keep(Set(cables.map(\.name)))
        publishProblem()
        onLook?(!cables.isEmpty)
    }

    private func listen(on cable: Cable) {
        let made = loopback
            ? try? NWListener(using: cable.parameters, on: Cable.loopbackPort)
            : try? NWListener(using: cable.parameters)
        guard let listener = made else { return report("cannot listen on \(cable.name), trying again") }
        entries[cable.name] = Entry(cable: cable, listener: listener)
        announce(listener)
        listener.newConnectionHandler = { [weak self] in self?.onConnection?($0, cable) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, self.entries[cable.name]?.listener === listener else { return }
            switch state {
            case .ready:
                self.report("listening on \(cable.name), port \(listener.port?.rawValue ?? 0)")
                self.problems.ready(on: cable.name)
            case .waiting(let error):
                self.report("waiting to listen on \(cable.name): \(error)")
                self.problems.report(error, on: cable.name)
            case .failed(let error):
                self.report("listening on \(cable.name) failed: \(error)")
                listener.cancel()
                self.entries[cable.name] = nil
                self.problems.report(error, on: cable.name)
            default:
                return
            }
            self.publishProblem()
        }
        listener.start(queue: queue)
    }

    private func announce(_ listener: NWListener) {
        guard !loopback else { return }
        let record = Announcement(id: id, state: isBusy ? .busy : .ready).record
        listener.service = NWListener.Service(type: Cable.serviceType, txtRecord: record)
    }

    private func publishProblem() {
        guard problems.current != published else { return }
        published = problems.current
        onProblem?(published)
    }

    /// Repeats nothing, so that waiting for a cable doesn't fill the log.
    private func report(_ status: String) {
        if status != lastStatus { log(status) }
        lastStatus = status
    }
}
