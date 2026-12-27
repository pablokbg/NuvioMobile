import XCTest
@testable import Nuvio

final class CastHttpProxyTests: XCTestCase {
    private func status(_ address: String) async -> Int? {
        guard let url = URL(string: address),
              let (_, response) = try? await URLSession(configuration: .ephemeral).data(from: url) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    func testOnlyServesSignedTargetsAndStops() async throws {
        let ip = try XCTUnwrap(CastMediaServer.wifiAddress())
        let proxy = CastHttpProxy()
        let json = #"{"X-Test":"1"}"#
        let address = try XCTUnwrap(proxy.address(for: "http://127.0.0.1:9/a.m3u8", headersJson: json, access: .host(ip)))
        let accepted = await status(address)
        XCTAssertEqual(accepted, 502)
        let other = Data("http://127.0.0.1:9/b.m3u8".utf8).base64EncodedString()
        var parts = try XCTUnwrap(URLComponents(string: address))
        parts.queryItems = parts.queryItems?.map { $0.name == "u" ? URLQueryItem(name: "u", value: other) : $0 }
        let forged = await status(try XCTUnwrap(parts.string))
        XCTAssertEqual(forged, 404)
        proxy.stop()
        let stopped = await status(address)
        XCTAssertNil(stopped)
    }

    func testRejectsOtherDevices() async throws {
        let proxy = CastHttpProxy()
        let address = try XCTUnwrap(
            proxy.address(for: "http://127.0.0.1:9/a.m3u8", headersJson: #"{"X-Test":"1"}"#, access: .host("203.0.113.1"))
        )
        let answer = await status(address)
        XCTAssertEqual(answer, 404)
        proxy.stop()
    }
}
