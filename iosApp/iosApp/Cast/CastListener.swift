import Foundation
import Network

final class CastListener {
    private static let retryDelay: TimeInterval = 1

    private let address: String
    private let queue: DispatchQueue
    private let onConnection: (NWConnection) -> Void
    private var listener: NWListener?
    private var onReady: ((UInt16?) -> Void)?
    private var port: NWEndpoint.Port?
    private var isCancelled = false

    init(address: String, queue: DispatchQueue, onConnection: @escaping (NWConnection) -> Void) {
        self.address = address
        self.queue = queue
        self.onConnection = onConnection
    }

    func start(onReady: @escaping (UInt16?) -> Void) {
        self.onReady = onReady
        listen()
    }

    func cancel() {
        isCancelled = true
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
                self.answer(listener.port?.rawValue)
            case .failed(let error):
                CastDiary.note("NuvioCast: local server lost (%@)", error.debugDescription)
                self.failed()
            default:
                break
            }
        }
        listener.newConnectionHandler = onConnection
        self.listener = listener
        listener.start(queue: queue)
    }

    private func failed() {
        if port == nil { cancel() } else { reopen() }
    }
}
