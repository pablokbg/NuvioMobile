import Foundation
import Network

final class CastMediaRelay: NSObject, URLSessionDataDelegate {
    private static let maximumHeaderBytes = 16_384
    private static let partBytes: Int64 = 16_777_216
    private static let bytesAhead = 33_554_432
    private static let maximumRetries = 30
    private static let retryDelay: TimeInterval = 1

    private let connection: NWConnection
    private let source: CastMediaSource
    private let subtitles: CastSubtitleDelivery?
    private let path: String
    private let queue: DispatchQueue
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()
    private var pendingBytes = 0
    private var partEnd: Int64 = 0
    private var isBetweenParts = false
    private var received: Int64 = 0
    private var retries = 0
    private var hasSentHead = false
    private var range = HTTPByteRange(start: 0, end: 0)
    private var isPartial = false
    private var isWaitingForSubtitles = false
    private var onFinish: (() -> Void)?
    var onProgress: (() -> Void)?
    var isAwaitingSource: Bool { pendingBytes == 0 && task != nil }

    init(
        connection: NWConnection,
        source: CastMediaSource,
        subtitles: CastSubtitleDelivery?,
        path: String,
        queue: DispatchQueue
    ) {
        self.connection = connection
        self.source = source
        self.subtitles = subtitles
        self.path = path
        self.queue = queue
    }

    func start(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed: self?.cancel()
            case .cancelled: self?.finish()
            default: break
            }
        }
        connection.start(queue: queue)
        readHeader()
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.session == nil, !self.isWaitingForSubtitles else { return }
            self.cancel()
        }
    }

    func cancel() {
        connection.cancel()
        finish()
    }

    private func finish() {
        task?.cancel()
        session?.invalidateAndCancel()
        let callback = onFinish
        onFinish = nil
        callback?()
    }

    private func readHeader() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            if let end = self.buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(String(decoding: self.buffer[..<end.lowerBound], as: UTF8.self))
            } else if isComplete || error != nil || self.buffer.count > Self.maximumHeaderBytes {
                self.cancel()
            } else {
                self.readHeader()
            }
        }
    }

    private func handle(_ header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        if let subtitles, request.count == 3, let format = ["srt", "ass"].first(where: {
            request[1] == CastMediaServer.subtitlesAddress(forVideo: path, format: $0)
        }) {
            deliver(subtitles, format: format, includesBody: request[0] == "GET")
            return
        }
        guard request.count == 3, request[1] == path else {
            respond("404 Not Found")
            return
        }
        let method = String(request[0])
        guard method == "GET" || method == "HEAD" else {
            respond("405 Method Not Allowed", ["Allow": "GET, HEAD"])
            return
        }
        let rangeHeader = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }.map { String($0.dropFirst(6)) }
        switch HTTPByteRange.resolve(rangeHeader, total: source.total) {
        case .unsatisfiable:
            respond("416 Range Not Satisfiable", ["Content-Range": "bytes */\(source.total)"])
            return
        case .full:
            range = HTTPByteRange(start: 0, end: source.total - 1)
        case .partial(let value):
            range = value
            isPartial = true
        }
        method == "HEAD" ? respond(status, mediaHeaders) : fetch()
    }

    private func deliver(_ subtitles: CastSubtitleDelivery, format: String, includesBody: Bool) {
        isWaitingForSubtitles = true
        subtitles.file(format) { [weak self] body in
            self?.queue.async {
                guard let self else { return }
                guard let body else {
                    self.respond("404 Not Found")
                    return
                }
                self.respond(
                    "200 OK",
                    ["Content-Type": "text/\(format); charset=utf-8", "Content-Length": "\(body.count)"],
                    body: includesBody ? body : Data()
                )
            }
        }
    }

    private var status: String { isPartial ? "206 Partial Content" : "200 OK" }

    private var mediaHeaders: [String: String] {
        var headers = [
            "Content-Type": source.contentType,
            "Content-Length": "\(range.length)",
            "Accept-Ranges": "bytes",
            "transferMode.dlna.org": "Streaming",
            "contentFeatures.dlna.org": CastMediaServer.dlnaFeatures,
        ]
        if isPartial { headers["Content-Range"] = "bytes \(range.start)-\(range.end)/\(source.total)" }
        return headers
    }

    private func fetch() {
        let delegateQueue = OperationQueue()
        delegateQueue.underlyingQueue = queue
        delegateQueue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        requestRemaining()
    }

    private func requestRemaining() {
        var request = URLRequest(url: source.url, timeoutInterval: 60)
        source.headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let start = range.start + received
        partEnd = min(range.end, start + Self.partBytes - 1)
        request.setValue(HTTPByteRange(start: start, end: partEnd).requestValue, forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        task = session?.dataTask(with: request)
        task?.resume()
    }

    private func requestNextPart() {
        guard isBetweenParts, pendingBytes < Self.bytesAhead, onFinish != nil else { return }
        isBetweenParts = false
        requestRemaining()
    }

    private func retry() {
        task = nil
        guard hasSentHead, retries < Self.maximumRetries else {
            cancel()
            return
        }
        retries += 1
        queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
            guard let self, self.onFinish != nil else { return }
            self.requestRemaining()
        }
    }

    private func respond(_ status: String, _ headers: [String: String] = ["Content-Length": "0"], body: Data = Data()) {
        connection.send(content: head(status, headers) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }

    private func head(_ status: String, _ headers: [String: String]) -> Data {
        var fields = headers
        if fields["Content-Length"] == nil { fields["Content-Length"] = "0" }
        fields["Connection"] = "close"
        return Data(("HTTP/1.1 \(status)\r\n" + fields.map { "\($0): \($1)\r\n" }.joined() + "\r\n").utf8)
    }

    private func send(_ data: Data) {
        pendingBytes += data.count
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.cancel()
                return
            }
            self.pendingBytes -= data.count
            self.onProgress?()
            self.requestNextPart()
        })
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard dataTask === task else {
            completionHandler(.cancel)
            return
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let isWhole = received == 0 && range.start == 0 && range.end == source.total - 1
        guard code == 206 || (code == 200 && isWhole) else {
            completionHandler(.cancel)
            hasSentHead ? retry() : respond("502 Bad Gateway")
            return
        }
        if !hasSentHead {
            hasSentHead = true
            send(head(status, mediaHeaders))
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        received += Int64(data.count)
        retries = 0
        send(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard onFinish != nil, task === self.task else { return }
        guard received >= range.length else {
            guard error == nil, range.start + received > partEnd else {
                retry()
                return
            }
            self.task = nil
            isBetweenParts = true
            requestNextPart()
            return
        }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }
}
