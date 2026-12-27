import Foundation

struct CastMediaSource {
    let url: URL
    let headers: [String: String]
    let total: Int64
    let contentType: String

    static func probe(
        url: URL,
        headers: [String: String],
        fallbackType: String,
        session: URLSession,
        retries: Int = 3,
        completion: @escaping (CastMediaSource?) -> Void
    ) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        Task {
            var response: HTTPURLResponse?
            var failure: Error?
            do {
                let (stream, answer) = try await session.bytes(for: request)
                stream.task.cancel()
                response = answer as? HTTPURLResponse
            } catch {
                failure = error
            }
            if retries > 0, isTemporary(response?.statusCode, failure) {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                    probe(
                        url: url,
                        headers: headers,
                        fallbackType: fallbackType,
                        session: session,
                        retries: retries - 1,
                        completion: completion
                    )
                }
                return
            }
            guard let response, response.statusCode == 206,
                  let total = HTTPByteRange.total(fromContentRange: response.value(forHTTPHeaderField: "Content-Range")),
                  total > 0 else {
                completion(nil)
                return
            }
            completion(CastMediaSource(
                url: url,
                headers: headers,
                total: total,
                contentType: contentType(response, fallback: fallbackType)
            ))
        }
    }

    private static func isTemporary(_ statusCode: Int?, _ error: Error?) -> Bool {
        guard let statusCode else { return (error as? URLError)?.code != .timedOut }
        return statusCode == 429 || (500...599).contains(statusCode)
    }

    var pathExtension: String {
        switch contentType {
        case "video/x-matroska": return "mkv"
        case "video/mp2t": return "ts"
        case "video/x-msvideo": return "avi"
        case "video/webm": return "webm"
        default: return "mp4"
        }
    }

    private static func contentType(_ response: HTTPURLResponse, fallback: String) -> String {
        let names = [response.suggestedFilename, response.url?.lastPathComponent]
        for name in names.compactMap({ $0?.lowercased() }) {
            if name.hasSuffix(".mkv") { return "video/x-matroska" }
            if name.hasSuffix(".mp4") || name.hasSuffix(".m4v") { return "video/mp4" }
            if name.hasSuffix(".avi") { return "video/x-msvideo" }
            if name.hasSuffix(".ts") || name.hasSuffix(".m2ts") { return "video/mp2t" }
            if name.hasSuffix(".webm") { return "video/webm" }
        }
        if let mime = response.mimeType?.lowercased(), mime.hasPrefix("video/") { return mime }
        return fallback
    }
}
