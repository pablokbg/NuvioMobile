import Foundation
import Network
import Security

final class CastHLSServer {
    private static let segmentsAhead = 3
    private static let segmentsKept = 6
    private static let maximumConnections = 16
    private static let maximumHeaderBytes = 16_384

    private let queue = DispatchQueue(label: "com.nuvio.cast.hls-server")
    private let production = DispatchQueue(label: "com.nuvio.cast.hls-production", qos: .userInitiated)
    private let remuxer: CastRemuxer
    private let allowedHost: String
    private let localAddress: String
    private let token: String
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var segments: [Int: Data] = [:]
    private var waiting: [Int: [NWConnection]] = [:]
    private var target: Int?
    private var isProducing = false

    init?(remuxer: CastRemuxer, allowedHost: String, localAddress: String) {
        guard let token = CastMediaServer.randomToken() else { return nil }
        self.remuxer = remuxer
        self.allowedHost = allowedHost
        self.localAddress = localAddress
        self.token = token
    }

    func start(completion: @escaping (String?) -> Void) {
        queue.async { [self] in
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(localAddress), port: .any)
            guard let listener = try? NWListener(using: parameters) else {
                completion(nil)
                return
            }
            var callback: ((String?) -> Void)? = completion
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    callback?("http://\(localAddress):\(listener?.port?.rawValue ?? 0)/\(token)/master.m3u8")
                    callback = nil
                case .failed, .cancelled:
                    callback?(nil)
                    callback = nil
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            self.listener = listener
            listener.start(queue: queue)
        }
    }

    func stop() {
        remuxer.cancel()
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            target = nil
            waiting.removeAll()
            segments.removeAll()
            connections.values.forEach { $0.cancel() }
            connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, connections.count < Self.maximumConnections, isAllowed(connection.endpoint) else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.forget(id)
            default: break
            }
        }
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func isAllowed(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(.ipv4(let address), _) = endpoint else { return false }
        return address.rawValue.map(String.init).joined(separator: ".") == allowedHost
    }

    private func forget(_ id: ObjectIdentifier) {
        connections[id] = nil
        for (index, list) in waiting {
            let remaining = list.filter { ObjectIdentifier($0) != id }
            waiting[index] = remaining.isEmpty ? nil : remaining
        }
    }

    private func read(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let buffer = received + (data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                handle(String(decoding: buffer[..<end.lowerBound], as: UTF8.self), connection)
            } else if isComplete || error != nil || buffer.count > Self.maximumHeaderBytes {
                connection.cancel()
            } else {
                read(connection, buffer)
            }
        }
    }

    private func handle(_ header: String, _ connection: NWConnection) {
        let request = header.components(separatedBy: "\r\n")[0].split(separator: " ")
        let prefix = "/\(token)/"
        guard request.count == 3, request[1].hasPrefix(prefix) else {
            respond(connection, "404 Not Found")
            return
        }
        guard request[0] != "OPTIONS" else {
            respond(connection, "204 No Content")
            return
        }
        guard request[0] == "GET" else {
            respond(connection, "405 Method Not Allowed")
            return
        }
        let name = String(request[1].dropFirst(prefix.count))
        switch name {
        case "master.m3u8":
            respond(connection, "200 OK", "application/vnd.apple.mpegurl", Data(remuxer.masterPlaylist.utf8))
        case "media.m3u8":
            respond(connection, "200 OK", "application/vnd.apple.mpegurl", Data(remuxer.plan.mediaPlaylist.utf8))
        case "init.mp4":
            respond(connection, "200 OK", "video/mp4", remuxer.initialization)
        default:
            guard name.hasSuffix(".m4s"), let index = Int(name.dropLast(4)), (0..<remuxer.plan.count).contains(index) else {
                respond(connection, "404 Not Found")
                return
            }
            deliver(index, connection)
        }
    }

    private func deliver(_ index: Int, _ connection: NWConnection) {
        target = index
        if let data = segments[index] {
            respond(connection, "200 OK", "video/iso.segment", data)
        } else {
            waiting[index, default: []].append(connection)
        }
        produceNext()
    }

    private func produceNext() {
        guard !isProducing, listener != nil, let index = nextIndex() else { return }
        isProducing = true
        production.async { [weak self] in
            guard let self else { return }
            let data = try? remuxer.segment(index)
            self.queue.async { self.finish(index, data) }
        }
    }

    private func finish(_ index: Int, _ data: Data?) {
        isProducing = false
        let connections = waiting.removeValue(forKey: index) ?? []
        if let data, listener != nil {
            segments[index] = data
            connections.forEach { respond($0, "200 OK", "video/iso.segment", data) }
            trim()
        } else {
            connections.forEach { respond($0, "503 Service Unavailable") }
            if waiting.isEmpty { target = nil }
        }
        produceNext()
    }

    private func nextIndex() -> Int? {
        if let target, waiting[target] != nil, segments[target] == nil { return target }
        if let pending = waiting.keys.min() { return pending }
        guard let target else { return nil }
        let last = min(target + Self.segmentsAhead, remuxer.plan.count - 1)
        guard target <= last else { return nil }
        return (target...last).first { segments[$0] == nil }
    }

    private func trim() {
        guard let target, segments.count > Self.segmentsKept else { return }
        let distant = segments.keys.sorted { abs($0 - target) < abs($1 - target) }.dropFirst(Self.segmentsKept)
        distant.forEach { segments[$0] = nil }
    }

    private func respond(_ connection: NWConnection, _ status: String, _ type: String? = nil, _ body: Data = Data()) {
        var lines = [
            "HTTP/1.1 \(status)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, OPTIONS",
            "Access-Control-Allow-Headers: *",
            "Access-Control-Allow-Private-Network: true",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        if let type { lines.append("Content-Type: \(type)") }
        let head = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        connection.send(
            content: head + body,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak connection] error in
                if error != nil { connection?.cancel() }
            }
        )
    }
}
