import Darwin
import Libavutil
import Network
import XCTest
@testable import Nuvio

final class CastLocalNetworkTests: XCTestCase {
    private let home = CastLocalNetwork(address: 0xC0A8_0125, mask: 0xFFFF_FF00)

    func testListsEveryNeighbourExceptItself() {
        XCTAssertEqual(home.neighbours.count, 253)
        XCTAssertEqual(home.neighbours.first, "192.168.1.1")
        XCTAssertEqual(home.neighbours.last, "192.168.1.254")
        XCTAssertFalse(home.neighbours.contains("192.168.1.37"))
    }

    func testLimitsTheSearchInLargeNetworks() {
        let large = CastLocalNetwork(address: 0x0A00_0205, mask: 0xFFFF_0000)
        XCTAssertEqual(large.neighbours.count, 253)
        XCTAssertEqual(large.neighbours.first, "10.0.2.1")
    }

    func testServesOnlyTheLocalNetwork() throws {
        let access = CastServerAccess.network(home)
        XCTAssertTrue(access.allows(try endpoint("192.168.1.90")))
        XCTAssertTrue(access.allows(try endpoint("192.168.1.37")))
        XCTAssertFalse(access.allows(try endpoint("192.168.2.90")))
        XCTAssertFalse(access.allows(try endpoint("8.8.8.8")))
        XCTAssertFalse(CastServerAccess.host("192.168.1.90").allows(try endpoint("192.168.1.91")))
    }

    func testReceiverKeepsAccessAfterChangingAddress() throws {
        let access = CastServerAccess.either("192.168.1.90", home)
        XCTAssertTrue(access.allows(try endpoint("192.168.1.90")))
        XCTAssertTrue(access.allows(try endpoint("192.168.1.91")))
        XCTAssertFalse(access.allows(try endpoint("10.0.0.38")))
    }

    func testServerNoticesThatTheDeviceMoved() {
        guard let address = CastMediaServer.wifiAddress() else { return }
        XCTAssertFalse(CastMediaServer.hasMoved(from: address))
        XCTAssertTrue(CastMediaServer.hasMoved(from: "192.0.2.1"))
    }

    func testAnnouncesTheVideoRange() {
        XCTAssertEqual(CastInitialization.videoRange(AVCOL_TRC_SMPTE2084), "PQ")
        XCTAssertEqual(CastInitialization.videoRange(AVCOL_TRC_ARIB_STD_B67), "HLG")
        XCTAssertNil(CastInitialization.videoRange(AVCOL_TRC_BT709))
    }

    func testAnnouncesTheFrameRate() {
        XCTAssertEqual(CastInitialization.framesPerSecond(AVRational(num: 24_000, den: 1_001)), "23.976")
        XCTAssertEqual(CastInitialization.framesPerSecond(AVRational(num: 0, den: 0)), "24.000")
    }

    private func endpoint(_ host: String) throws -> NWEndpoint {
        .hostPort(host: .ipv4(try XCTUnwrap(IPv4Address(host))), port: 80)
    }

    func testFindsOnlyOpenPorts() throws {
        let listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let port = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic -> UInt16 in
                XCTAssertEqual(bind(listener, generic, length), 0)
                XCTAssertEqual(listen(listener, 4), 0)
                XCTAssertEqual(getsockname(listener, generic, &length), 0)
                return generic.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
            }
        }
        let finished = expectation(description: "probe")
        DlnaPortProbe().openPorts(host: "127.0.0.1", ports: [1, port]) { ports in
            XCTAssertEqual(ports, [port])
            finished.fulfill()
        }
        wait(for: [finished], timeout: 3)
    }
}
