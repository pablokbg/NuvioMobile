import Foundation

final class MatroskaSubtitleLoader {
    private static let headerSizes = [1_048_576, 8_388_608]
    private static let largestCues: Int64 = 16_777_216
    private static let blockBytes: Int64 = 2_048
    private static let openingConnections = 16
    private static let steadyConnections = 8
    private static let openingTime: TimeInterval = 10

    private var headers: [String: String]
    private let session: URLSession
    private var url: URL

    init(url: URL, headers: [String: String]) {
        self.url = url
        self.headers = headers
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = Self.openingConnections
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    func load(
        _ choice: CastSubtitleChoice,
        queue: MatroskaSubtitleQueue,
        onIndexed: ([Int64]) -> Void,
        onCue: @escaping (CastSubtitleCue?, Int64) -> Void
    ) async {
        guard let header = await header(),
              let track = MatroskaSubtitleIndex.choose(header.tracks, index: choice.trackIndex, language: choice.language),
              let points = await points(track, header), !points.isEmpty else { return }
        onIndexed(points.map(\.startMs))
        queue.fill(points)
        await withTaskGroup(of: Void.self) { group in
            let opening = Date(timeIntervalSinceNow: Self.openingTime)
            var active = 0
            while true {
                while active >= (Date() < opening ? Self.openingConnections : Self.steadyConnections) {
                    await group.next()
                    active -= 1
                }
                guard !Task.isCancelled, let point = queue.next() else { break }
                active += 1
                group.addTask { [self] in
                    onCue(await cue(point, track, header.timescale), point.startMs)
                }
            }
        }
    }

    private func header() async -> MatroskaSubtitleIndex.Header? {
        for size in Self.headerSizes {
            guard let (data, final) = await bytes(0, Int64(size)) else { return nil }
            if final.host != url.host {
                headers = headers.filter { !["authorization", "cookie"].contains($0.key.lowercased()) }
            }
            url = final
            if let header = MatroskaSubtitleIndex.header(data) { return header }
            guard EBMLElement.read(data, at: 0, limit: data.count)?.id == 0x1A45_DFA3 else { return nil }
        }
        return nil
    }

    private func points(
        _ track: MatroskaSubtitleTrack,
        _ header: MatroskaSubtitleIndex.Header
    ) async -> [MatroskaSubtitlePoint]? {
        guard let (start, _) = await bytes(header.cuesPosition, 16),
              let id = EBMLElement.number(start, at: 0, limit: start.count, keepsMarker: true), id.value == 0x1C53_BB6B,
              let size = EBMLElement.number(start, at: id.length, limit: start.count, keepsMarker: false),
              size.value <= UInt64(Self.largestCues),
              let (data, _) = await bytes(header.cuesPosition, Int64(id.length + size.length) + Int64(size.value))
        else { return nil }
        return MatroskaSubtitleIndex.points(data, track: track.number, header: header)
    }

    private func cue(
        _ point: MatroskaSubtitlePoint,
        _ track: MatroskaSubtitleTrack,
        _ timescale: Double
    ) async -> CastSubtitleCue? {
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000) }
            guard !Task.isCancelled else { return nil }
            if let (data, _) = await bytes(point.cluster + point.offset, Self.blockBytes) {
                return MatroskaSubtitleIndex.cue(data, point: point, track: track, timescale: timescale)
            }
        }
        return nil
    }

    private func bytes(_ start: Int64, _ count: Int64) async -> ([UInt8], URL)? {
        var request = URLRequest(url: url)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("bytes=\(start)-\(start + count - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        guard let (stream, response) = try? await session.bytes(for: request) else { return nil }
        guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
            stream.task.cancel()
            return nil
        }
        var data: [UInt8] = []
        data.reserveCapacity(Int(count))
        do {
            for try await byte in stream { data.append(byte) }
        } catch {
            return nil
        }
        return (data, http.url ?? url)
    }
}
