import Foundation
import Network

struct DiscoveredTV: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let endpoint: NWEndpoint

    static func == (lhs: DiscoveredTV, rhs: DiscoveredTV) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

final class TVDiscovery: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.throw.discovery")
    private var browser: NWBrowser?
    var onUpdate: (@Sendable ([DiscoveredTV]) -> Void)?

    func start() {
        stop()
        let params = NWParameters()
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: ThrowProtocol.serviceType, domain: "local.")
        let browser = NWBrowser(for: descriptor, using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            var found: [DiscoveredTV] = []
            for result in results {
                if case let .service(name, type, domain, _) = result.endpoint {
                    let id = "\(name).\(type).\(domain)"
                    found.append(DiscoveredTV(id: id, name: name, endpoint: result.endpoint))
                }
            }
            found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self?.onUpdate?(found)
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
