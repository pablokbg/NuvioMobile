import Foundation
import Network

final class CastListener {
    private static let retryDelay: TimeInterval = 1
    private static let lookInterval: TimeInterval = 2

    private let address: String
    private let hasAddress: () -> Bool
    private let queue: DispatchQueue
    private let onConnection: (NWConnection) -> Void
    private var listener: NWListener?
    private var onReady: ((UInt16?) -> Void)?
    private var port: NWEndpoint.Port?
    private var isCancelled = false
    private var isAway = false
    private var isLost = false
    private var watch: DispatchSourceTimer?

    init(
        address: String,
        queue: DispatchQueue,
        hasAddress: (() -> Bool)? = nil,
        onConnection: @escaping (NWConnection) -> Void
    ) {
        self.address = address
        self.hasAddress = hasAddress ?? { CastMediaServer.wifiAddress() == address }
        self.queue = queue
        self.onConnection = onConnection
    }

    func start(onReady: @escaping (UInt16?) -> Void) {
        self.onReady = onReady
        listen()
        let watch = DispatchSource.makeTimerSource(queue: queue)
        watch.schedule(deadline: .now() + Self.lookInterval, repeating: Self.lookInterval)
        watch.setEventHandler { [weak self] in self?.look() }
        self.watch = watch
        watch.resume()
    }

    private func look() {
        let isPresent = hasAddress()
        guard isPresent == isAway else { return }
        isAway = !isPresent
        CastDiary.note("CastPulse: local server %@", isPresent ? "has its network back" : "has no network")
        if isPresent { reopen() }
    }

    func cancel() {
        isCancelled = true
        watch?.cancel()
        watch = nil
        listener?.cancel()
        listener = nil
        answer(nil)
    }

    func reopen() {
        guard !isCancelled else { return }
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
            guard let self, !self.isCancelled, self.listener == nil else { return }
            self.listen()
        }
    }

    private func answer(_ value: UInt16?) {
        let callback = onReady
        onReady = nil
        callback?(value)
    }

    private func listen() {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = port != nil
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: port ?? .any)
        guard let listener = try? NWListener(using: parameters) else {
            failed()
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, listener === self.listener else { return }
            switch state {
            case .ready:
                self.port = listener.port
                if self.isLost { CastDiary.note("CastPulse: local server ready again") }
                self.isLost = false
                self.answer(listener.port?.rawValue)
            case .failed(let error):
                self.lost(error)
            case .waiting(let error):
                if self.port != nil { self.lost(error) }
            default:
                break
            }
        }
        listener.newConnectionHandler = onConnection
        self.listener = listener
        listener.start(queue: queue)
    }

    private func lost(_ error: NWError) {
        if !isLost { CastDiary.note("CastPulse: local server lost (%@)", error.debugDescription) }
        isLost = true
        failed()
    }

    private func failed() {
        if port == nil { cancel() } else { reopen() }
    }
}
