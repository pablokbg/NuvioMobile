import Darwin
import Foundation

final class DlnaPortProbe {
    static let ports = Array(UInt16(1024)...2200)
    private static let batchSize = 64
    private static let timeoutMs: Int32 = 300

    private let queue = DispatchQueue(label: "com.nuvio.dlna.probe", qos: .utility)
    private let lock = NSLock()
    private var running: Set<String> = []

    func openPorts(host: String, ports: [UInt16] = DlnaPortProbe.ports, completion: @escaping ([UInt16]) -> Void) {
        guard lock.withLock({ running.insert(host).inserted }) else { return }
        queue.async { [self] in
            let open = stride(from: 0, to: ports.count, by: Self.batchSize).flatMap { start in
                Self.connect(host: host, ports: ports[start..<min(start + Self.batchSize, ports.count)])
            }
            _ = lock.withLock { running.remove(host) }
            completion(open)
        }
    }

    private static func connect(host: String, ports: ArraySlice<UInt16>) -> [UInt16] {
        var open: [UInt16] = []
        var pending: [(descriptor: pollfd, port: UInt16)] = []
        for port in ports {
            let descriptor = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard descriptor >= 0 else { continue }
            _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
            if start(descriptor, host: host, port: port) == 0 {
                open.append(port)
                close(descriptor)
            } else if errno == EINPROGRESS {
                pending.append((pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0), port))
            } else {
                close(descriptor)
            }
        }
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
        while !pending.isEmpty {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { break }
            var descriptors = pending.map(\.descriptor)
            let remaining = Int32((deadline - now) / 1_000_000) + 1
            guard poll(&descriptors, nfds_t(descriptors.count), remaining) > 0 else { break }
            var waiting: [(descriptor: pollfd, port: UInt16)] = []
            for (item, polled) in zip(pending, descriptors) {
                guard polled.revents != 0 else { waiting.append(item); continue }
                if connectionError(polled.fd) == 0 { open.append(item.port) }
                close(polled.fd)
            }
            pending = waiting
        }
        pending.forEach { close($0.descriptor.fd) }
        return open
    }

    private static func start(_ descriptor: Int32, host: String, port: UInt16) -> Int32 {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private static func connectionError(_ descriptor: Int32) -> Int32 {
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return errno }
        return error
    }
}
