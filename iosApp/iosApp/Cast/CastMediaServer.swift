import Foundation
import Network
import Security

final class CastMediaServer {
    static let dlnaFeatures = "DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000"

    private let queue = DispatchQueue(label: "com.nuvio.cast.media-server")
    private let source: CastMediaSource
    private let subtitles: CastSubtitleDelivery?
    private let allowedHost: String
    private let localAddress: String
    private let path: String
    private var listener: NWListener?
    private var relays: [ObjectIdentifier: CastMediaRelay] = [:]

    init?(
        source: CastMediaSource,
        subtitles: CastSubtitles? = nil,
        subtitleStyle: CastSubtitleStyle = .standard,
        startMs: Int64 = 0,
        allowedHost: String,
        localAddress: String
    ) {
        guard let token = Self.randomToken() else { return nil }
        self.source = source
        self.subtitles = subtitles.map { CastSubtitleDelivery($0, style: subtitleStyle, startMs: startMs) }
        self.allowedHost = allowedHost
        self.localAddress = localAddress
        path = "/\(token)/video.\(source.pathExtension)"
    }

    static func subtitlesAddress(forVideo address: String, format: String = "srt") -> String {
        guard let dot = address.lastIndex(of: "."), !address[dot...].contains("/") else { return "\(address).\(format)" }
        return "\(address[..<dot]).\(format)"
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
                    let port = listener?.port?.rawValue ?? 0
                    callback?("http://\(self.localAddress):\(port)\(self.path)")
                    callback = nil
                case .failed, .cancelled:
                    callback?(nil)
                    callback = nil
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            self.listener = listener
            listener.start(queue: queue)
        }
    }

    func isMissingSubtitles(at positionMs: Int64) -> Bool { subtitles?.isMissingCues(at: positionMs) ?? false }

    func stop(keepsSubtitles: Bool = false) {
        if !keepsSubtitles { subtitles?.cancel() }
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            relays.values.forEach { $0.cancel() }
            relays.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, relays.count < 16, isAllowed(connection.endpoint) else {
            connection.cancel()
            return
        }
        let relay = CastMediaRelay(
            connection: connection,
            source: source,
            subtitles: subtitles,
            path: path,
            queue: queue
        )
        let id = ObjectIdentifier(relay)
        relays[id] = relay
        relay.start { [weak self] in self?.relays[id] = nil }
    }

    private func isAllowed(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(.ipv4(let address), _) = endpoint else { return false }
        return address.rawValue.map(String.init).joined(separator: ".") == allowedHost
    }

    static func randomToken() -> String? {
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func wifiAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        for pointer in sequence(first: interfaces, next: { $0?.pointee.ifa_next }) {
            guard let interface = pointer?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}
