import Darwin
import Foundation
import Network

struct CastLocalNetwork: Equatable {
    private static let smallestMask: UInt32 = 0xFFFF_FF00

    let address: UInt32
    let mask: UInt32

    func contains(_ host: UInt32) -> Bool { host & mask == address & mask }

    var neighbours: [String] {
        let mask = mask | Self.smallestMask
        let network = address & mask
        guard ~mask > 1 else { return [] }
        return (1..<(~mask)).map { network + $0 }.filter { $0 != address }.map(Self.text)
    }

    static func wifi() -> CastLocalNetwork? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        for pointer in sequence(first: interfaces, next: { $0?.pointee.ifa_next }) {
            guard let interface = pointer?.pointee, String(cString: interface.ifa_name) == "en0",
                  let address = value(interface.ifa_addr), let mask = value(interface.ifa_netmask) else { continue }
            return CastLocalNetwork(address: address, mask: mask)
        }
        return nil
    }

    private static func value(_ pointer: UnsafeMutablePointer<sockaddr>?) -> UInt32? {
        guard let pointer, pointer.pointee.sa_family == UInt8(AF_INET) else { return nil }
        return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
            UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
        }
    }

    private static func text(_ value: UInt32) -> String {
        [24, 16, 8, 0].map { String(value >> $0 & 0xFF) }.joined(separator: ".")
    }
}

enum CastServerAccess {
    case host(String)
    case network(CastLocalNetwork)
    case either(String, CastLocalNetwork)

    static func receiver(_ host: String) -> CastServerAccess {
        CastLocalNetwork.wifi().map { .either(host, $0) } ?? .host(host)
    }

    func allows(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(.ipv4(let address), _) = endpoint else { return false }
        let bytes = address.rawValue
        switch self {
        case .host(let host):
            return bytes.map(String.init).joined(separator: ".") == host
        case .network(let network):
            return network.contains(bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        case .either(let host, let network):
            return Self.host(host).allows(endpoint) || Self.network(network).allows(endpoint)
        }
    }
}
