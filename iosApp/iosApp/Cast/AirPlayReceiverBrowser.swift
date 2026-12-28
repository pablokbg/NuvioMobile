import Foundation
import Network

final class AirPlayReceiverBrowser {
    static let shared = AirPlayReceiverBrowser()

    private static let retryDelay: TimeInterval = 2

    private let queue = DispatchQueue(label: "com.nuvio.airplay.browser")
    private var browser: NWBrowser?
    private var receivers: [String: AirPlayReceiver] = [:]
    private var addresses: [String: String] = [:]
    private var lookups: [String: NWConnection] = [:]

    var dlnaHosts: [String] {
        queue.sync { receivers.values.filter(\.mayOfferDlna).compactMap { addresses[$0.name] } }
    }

    func supportsVideo(_ name: String) -> Bool? {
        queue.sync { receivers[name]?.supportsVideo }
    }

    func start() {
        queue.async { [self] in
            guard browser == nil else { return }
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in self?.update(results) }
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                guard case .failed(let error) = state, let self, self.browser === browser else { return }
                CastDiary.note("NuvioAirPlay: search failed: %@", error.debugDescription)
                self.cancel()
                self.queue.asyncAfter(deadline: .now() + Self.retryDelay) { self.start() }
            }
            self.browser = browser
            browser.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in cancel() }
    }

    private func cancel() {
        browser?.cancel()
        browser = nil
        lookups.values.forEach { $0.cancel() }
        lookups = [:]
        addresses = [:]
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [String: AirPlayReceiver] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            var record: [String: String] = [:]
            if case .bonjour(let text) = result.metadata { record = text.dictionary }
            let receiver = AirPlayReceiver(name: name, record: record)
            found[name] = receiver
            if receiver.mayOfferDlna { resolve(name, result.endpoint) }
        }
        receivers = found
        addresses = addresses.filter { found[$0.key] != nil }
    }

    private func resolve(_ name: String, _ endpoint: NWEndpoint) {
        guard addresses[name] == nil, lookups[name] == nil else { return }
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        lookups[name] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.lookups[name] === connection else { return }
            switch state {
            case .ready:
                self.addresses[name] = connection.currentPath?.remoteEndpoint.flatMap(Self.address)
                self.finishLookup(name)
            case .waiting, .failed:
                self.finishLookup(name)
                self.queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
                    guard let self, self.browser != nil, self.receivers[name] != nil else { return }
                    self.resolve(name, endpoint)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func finishLookup(_ name: String) {
        lookups.removeValue(forKey: name)?.cancel()
    }

    private static func address(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(.ipv4(let address), _) = endpoint else { return nil }
        return address.rawValue.map(String.init).joined(separator: ".")
    }
}
