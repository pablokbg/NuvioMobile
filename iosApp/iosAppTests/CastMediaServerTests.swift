import Network
import os
import XCTest
@testable import Nuvio

final class CastMediaServerTests: XCTestCase {
    private let media = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    func testResolvesRanges() {
        func range(_ start: Int64, _ end: Int64) -> HTTPByteRange.Resolution { .partial(HTTPByteRange(start: start, end: end)) }
        XCTAssertEqual(HTTPByteRange.resolve(nil, total: 100), .full)
        XCTAssertEqual(HTTPByteRange.resolve("bytes=0-", total: 100), range(0, 99))
        XCTAssertEqual(HTTPByteRange.resolve(" bytes=10-19", total: 100), range(10, 19))
        XCTAssertEqual(HTTPByteRange.resolve("bytes=90-500", total: 100), range(90, 99))
        XCTAssertEqual(HTTPByteRange.resolve("bytes=-10", total: 100), range(90, 99))
        XCTAssertEqual(HTTPByteRange.resolve("bytes=-500", total: 100), range(0, 99))
        XCTAssertEqual(HTTPByteRange.resolve("bytes=100-", total: 100), .unsatisfiable)
        XCTAssertEqual(HTTPByteRange.resolve("bytes=-0", total: 100), .unsatisfiable)
        for invalid in ["bytes=20-10", "bytes=a-b", "bytes=0-1,5-6", "bytes=", "items=0-1"] {
            XCTAssertEqual(HTTPByteRange.resolve(invalid, total: 100), .full, invalid)
        }
    }

    func testListenerComesBackOnTheSamePort() async throws {
        let queue = DispatchQueue(label: "listener-test")
        let answer = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)
        let listener = CastListener(address: "127.0.0.1", queue: queue) { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                connection.send(content: answer, isComplete: true, completion: .contentProcessed { _ in })
            }
        }
        let started = await withCheckedContinuation { continuation in
            queue.async { listener.start { continuation.resume(returning: $0) } }
        }
        let port = try XCTUnwrap(started)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        let before = try await fetch(url)
        XCTAssertEqual(before.0, Data("ok".utf8))

        queue.async { listener.reopen() }
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let after = try await fetch(url)
        XCTAssertEqual(after.0, Data("ok".utf8))

        queue.async { listener.cancel() }
    }

    func testListenerReopensWhenTheNetworkReturns() async throws {
        let queue = DispatchQueue(label: "listener-network-test")
        let hasNetwork = OSAllocatedUnfairLock(initialState: true)
        let answer = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)
        let listener = CastListener(
            address: "127.0.0.1",
            queue: queue,
            hasAddress: { hasNetwork.withLock { $0 } }
        ) { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                connection.send(content: answer, isComplete: true, completion: .contentProcessed { _ in })
            }
        }
        let started = await withCheckedContinuation { continuation in
            queue.async { listener.start { continuation.resume(returning: $0) } }
        }
        let port = try XCTUnwrap(started)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        hasNetwork.withLock { $0 = false }
        try await Task.sleep(nanoseconds: 2_500_000_000)
        hasNetwork.withLock { $0 = true }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        let after = try await fetch(url)
        XCTAssertEqual(after.0, Data("ok".utf8))
        queue.async { listener.cancel() }
    }

    func testReadsTotalFromContentRange() {
        XCTAssertEqual(HTTPByteRange.total(fromContentRange: "bytes 0-0/4372373"), 4_372_373)
        XCTAssertNil(HTTPByteRange.total(fromContentRange: "bytes 0-0/*"))
        XCTAssertNil(HTTPByteRange.total(fromContentRange: nil))
    }

    func testServesOnlyTheTokenPathWithRanges() async throws {
        let origin = try await OriginServer(media: media)
        defer { origin.stop() }
        let probed = await probe(origin.url, headers: ["X-Test": "yes"])
        let source = try XCTUnwrap(probed)
        XCTAssertEqual(source.total, Int64(media.count))
        XCTAssertEqual(source.contentType, "video/x-matroska")

        let server = try XCTUnwrap(CastMediaServer(source: source, access: .host("127.0.0.1"), localAddress: "127.0.0.1"))
        let started = await withCheckedContinuation { continuation in server.start { continuation.resume(returning: $0) } }
        let url = try XCTUnwrap(started.flatMap(URL.init))

        let full = try await fetch(url)
        XCTAssertEqual(full.1.statusCode, 200)
        XCTAssertEqual(full.0, media)

        let partial = try await fetch(url, range: "bytes=1000-200999")
        XCTAssertEqual(partial.1.statusCode, 206)
        XCTAssertEqual(partial.0, media[1000..<201_000])
        XCTAssertEqual(partial.1.value(forHTTPHeaderField: "Content-Range"), "bytes 1000-200999/300000")

        let suffix = try await fetch(url, range: "bytes=-500")
        XCTAssertEqual(suffix.0, media.suffix(500))

        let head = try await fetch(url, method: "HEAD")
        XCTAssertEqual(head.1.value(forHTTPHeaderField: "Content-Length"), "300000")
        XCTAssertTrue(head.0.isEmpty)

        let beyond = try await fetch(url, range: "bytes=300000-")
        XCTAssertEqual(beyond.1.statusCode, 416)
        let post = try await fetch(url, method: "POST")
        XCTAssertEqual(post.1.statusCode, 405)
        for path in ["/", "/p/s1", "/video.mkv", "/?u=aHR0cDovL2V4YW1wbGUuY29t"] {
            let other = try await fetch(try XCTUnwrap(URL(string: path, relativeTo: url)))
            XCTAssertEqual(other.1.statusCode, 404, path)
        }

        server.stop()
        do {
            _ = try await fetch(url)
            XCTFail("Server still answers after stop")
        } catch {}
    }

    func testResumesWhenTheSourceDrops() async throws {
        let origin = try await OriginServer(media: media, dropsAfter: 120_000)
        defer { origin.stop() }
        let probed = await probe(origin.url, headers: ["X-Test": "yes"])
        let source = try XCTUnwrap(probed)
        let server = try XCTUnwrap(CastMediaServer(source: source, access: .host("127.0.0.1"), localAddress: "127.0.0.1"))
        defer { server.stop() }
        let started = await withCheckedContinuation { continuation in server.start { continuation.resume(returning: $0) } }
        let (data, response) = try await fetch(try XCTUnwrap(started.flatMap(URL.init)))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, media)
    }

    func testReadsOnlyALittleAheadOfTheReceiver() async throws {
        let film = Data(count: 90_000_000)
        let origin = try await OriginServer(media: film)
        defer { origin.stop() }
        let probed = await probe(origin.url, headers: ["X-Test": "yes"])
        let source = try XCTUnwrap(probed)
        let server = try XCTUnwrap(CastMediaServer(source: source, access: .host("127.0.0.1"), localAddress: "127.0.0.1"))
        defer { server.stop() }
        let started = await withCheckedContinuation { continuation in server.start { continuation.resume(returning: $0) } }
        let url = try XCTUnwrap(started.flatMap(URL.init))
        let port = try XCTUnwrap(url.port.flatMap { NWEndpoint.Port(rawValue: UInt16($0)) })
        let receiver = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        receiver.start(queue: .global())
        defer { receiver.cancel() }
        receiver.send(content: Data("GET \(url.path) HTTP/1.1\r\nHost: tv\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertGreaterThan(origin.requestedBytes, 16_000_000)
        XCTAssertLessThan(origin.requestedBytes, 60_000_000)

        let whole = try await fetch(url)
        XCTAssertEqual(whole.0.count, film.count)
    }

    func testRetriesABusySource() async throws {
        let origin = try await OriginServer(media: media, busyResponses: 2)
        defer { origin.stop() }
        let source = await probe(origin.url, headers: ["X-Test": "yes"])
        XCTAssertEqual(source?.total, Int64(media.count))
    }

    func testRejectsOtherDevices() async throws {
        let origin = try await OriginServer(media: media)
        defer { origin.stop() }
        let probed = await probe(origin.url, headers: ["X-Test": "yes"])
        let source = try XCTUnwrap(probed)
        let server = try XCTUnwrap(CastMediaServer(source: source, access: .host("192.0.2.1"), localAddress: "127.0.0.1"))
        defer { server.stop() }
        let started = await withCheckedContinuation { continuation in server.start { continuation.resume(returning: $0) } }
        let url = try XCTUnwrap(started.flatMap(URL.init))
        do {
            _ = try await fetch(url)
            XCTFail("Another device was allowed")
        } catch {}
    }

    func testAirPlayRejectsUnsupportedMedia() {
        XCTAssertNotNil(AirPlayMediaSupport.playableURL("https://example.com/a.mp4", contentType: "video/mp4"))
        XCTAssertNotNil(AirPlayMediaSupport.playableURL("https://example.com/a.m3u8", contentType: "application/x-mpegURL"))
        XCTAssertNil(AirPlayMediaSupport.playableURL("https://example.com/a.mkv", contentType: "video/x-matroska"))
        XCTAssertNil(AirPlayMediaSupport.playableURL("http://127.0.0.1:80/a.mp4", contentType: "video/mp4"))
        XCTAssertNil(AirPlayMediaSupport.playableURL("file:///a.mp4", contentType: "video/mp4"))
    }

    private func probe(_ url: URL, headers: [String: String]) async -> CastMediaSource? {
        await withCheckedContinuation { continuation in
            CastMediaSource.probe(url: url, headers: headers, fallbackType: "video/mp4", session: .shared) {
                continuation.resume(returning: $0)
            }
        }
    }

    private func fetch(_ url: URL, method: String = "GET", range: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = method
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }
}

private final class OriginServer {
    let url: URL
    private let listener: NWListener
    private let requested = OSAllocatedUnfairLock(initialState: 0)

    var requestedBytes: Int { requested.withLock { $0 } }

    init(media: Data, dropsAfter limit: Int = .max, busyResponses: Int = 0) async throws {
        let remaining = OSAllocatedUnfairLock(initialState: busyResponses)
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [requested] connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                if remaining.withLock({ count in
                    defer { count = max(0, count - 1) }
                    return count > 0
                }) {
                    connection.send(content: Data("HTTP/1.1 429 Too Many Requests\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let range = request.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("range:") }?.dropFirst(6)
                guard request.lowercased().contains("x-test: yes"),
                      case .partial(let value) = HTTPByteRange.resolve(range.map(String.init), total: Int64(media.count)) else {
                    connection.send(content: Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                let head = "HTTP/1.1 206 Partial Content\r\nContent-Type: application/octet-stream\r\nContent-Length: \(value.length)\r\n" +
                    "Content-Range: bytes \(value.start)-\(value.end)/\(media.count)\r\nConnection: close\r\n\r\n"
                let body = media[Int(value.start)...Int(value.end)]
                requested.withLock { $0 += body.count }
                connection.send(content: Data(head.utf8) + body.prefix(limit), isComplete: true, completion: .contentProcessed { _ in
                    if body.count > limit { connection.cancel() }
                })
            }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var pending: CheckedContinuation<UInt16, Error>? = continuation
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    pending?.resume(returning: listener.port?.rawValue ?? 0)
                    pending = nil
                case .failed(let error):
                    pending?.resume(throwing: error)
                    pending = nil
                default:
                    break
                }
            }
            listener.start(queue: .global())
        }
        url = URL(string: "http://127.0.0.1:\(port)/movie.mkv")!
    }

    func stop() { listener.cancel() }
}
