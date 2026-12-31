import Foundation
import Network
import Security

protocol CastLocalServer: AnyObject {
    var hasMoved: Bool { get }
    var isUnreachable: Bool { get }
    func isMissingSubtitles(at positionMs: Int64) -> Bool
    func stop(keepsSubtitles: Bool)
}

extension CastLocalServer {
    func stop() { stop(keepsSubtitles: false) }
}

final class CastMediaServer: CastLocalServer {
    static let dlnaFeatures = "DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000"

    private let queue = DispatchQueue(label: "com.nuvio.cast.media-server")
    private let source: CastMediaSource
    private let subtitles: CastSubtitleDelivery?
    private let access: CastServerAccess
    private let localAddress: String
    private let path: String
    private var listener: CastListener?
    private var relays: [ObjectIdentifier: CastMediaRelay] = [:]
    private var lastContact: TimeInterval? { didSet { CastPulse.shared.contacted() } }

    init?(
        source: CastMediaSource,
        subtitles: CastSubtitles? = nil,
        subtitleStyle: CastSubtitleStyle = .standard,
        startMs: Int64 = 0,
        access: CastServerAccess,
        localAddress: String
    ) {
        guard let token = Self.randomToken() else { return nil }
        self.source = source
        self.subtitles = subtitles.map { CastSubtitleDelivery($0, style: subtitleStyle, startMs: startMs) }
        self.access = access
        self.localAddress = localAddress
        path = "/\(token)/video.\(source.pathExtension)"
    }

    static func subtitlesAddress(forVideo address: String, format: String = "srt") -> String {
        guard let dot = address.lastIndex(of: "."), !address[dot...].contains("/") else { return "\(address).\(format)" }
        return "\(address[..<dot]).\(format)"
    }

    func start(completion: @escaping (String?) -> Void) {
        queue.async { [self] in
            let listener = CastListener(address: localAddress, queue: queue) { [weak self] in self?.accept($0) }
            self.listener = listener
            listener.start { [weak self] port in
                guard let self else { return }
                completion(port.map { "http://\(self.localAddress):\($0)\(self.path)" })
            }
        }
    }

    var hasMoved: Bool { Self.hasMoved(from: localAddress) }

    var isUnreachable: Bool {
        queue.sync {
            !relays.values.contains { $0.isAwaitingSource } &&
                lastContact.map { CastRecovery.now - $0 > CastRecovery.contactMemory } ?? true
        }
    }

    func isMissingSubtitles(at positionMs: Int64) -> Bool { subtitles?.isMissingCues(at: positionMs) ?? false }

    func stop(keepsSubtitles: Bool) {
        if !keepsSubtitles { subtitles?.cancel() }
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            relays.values.forEach { $0.cancel() }
            relays.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, relays.count < 16, access.allows(connection.endpoint) else {
            connection.cancel()
            return
        }
        lastContact = CastRecovery.now
        let relay = CastMediaRelay(
            connection: connection,
            source: source,
            subtitles: subtitles,
            path: path,
            queue: queue
        )
        let id = ObjectIdentifier(relay)
        relays[id] = relay
        relay.onProgress = { [weak self] in self?.lastContact = CastRecovery.now }
        relay.start { [weak self] in self?.relays[id] = nil }
    }

    static func randomToken() -> String? {
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func hasMoved(from address: String) -> Bool { wifiAddress().map { $0 != address } ?? false }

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
