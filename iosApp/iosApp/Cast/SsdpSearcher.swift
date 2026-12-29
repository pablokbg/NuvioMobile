import Darwin
import Foundation

final class SsdpSearcher {
    static let group = "239.255.255.250"

    private let queue: DispatchQueue
    private let onResponse: (String) -> Void
    private var descriptor: Int32 = -1
    private var source: DispatchSourceRead?
    private var localAddress: String?
    private(set) var isMulticastBlocked = false

    init(queue: DispatchQueue, onResponse: @escaping (String) -> Void) {
        self.queue = queue
        self.onResponse = onResponse
    }

    func search(target: String, host: String, port: UInt16) {
        if host == Self.group, let localAddress, CastMediaServer.hasMoved(from: localAddress) { stop() }
        guard open() else { return }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let message = Array((
            "M-SEARCH * HTTP/1.1\r\nHOST: \(Self.group):\(port)\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(target)\r\n\r\n"
        ).utf8)
        let sent = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(descriptor, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard host == Self.group else { return }
        if sent < 0, !isMulticastBlocked { CastDiary.note("NuvioCastDlna: search blocked (%d)", errno) }
        isMulticastBlocked = sent < 0
    }

    func stop() {
        source?.cancel()
        source = nil
        descriptor = -1
    }

    private func open() -> Bool {
        if descriptor >= 0 { return true }
        guard let wifi = CastMediaServer.wifiAddress() else { return false }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var interface = in_addr(s_addr: inet_addr(wifi))
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &interface, socklen_t(MemoryLayout<in_addr>.size))
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let count = recv(fd, &buffer, buffer.count, 0)
                guard count > 0 else { return }
                self?.onResponse(String(decoding: buffer[..<count], as: UTF8.self))
            }
        }
        source.setCancelHandler { close(fd) }
        descriptor = fd
        localAddress = wifi
        self.source = source
        source.resume()
        return true
    }
}
