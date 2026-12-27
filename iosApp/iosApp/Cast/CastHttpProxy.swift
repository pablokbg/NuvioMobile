import CryptoKit
import Foundation
import Darwin
import Network

final class CastHttpProxy: NSObject {
    private struct Source {
        let token: String
        let key: SymmetricKey
        let headers: [String: String]
        let host: String?
        let access: CastServerAccess
        let ip: String
        let port: UInt16

        func address(for target: String) -> String {
            "http://\(ip):\(port)/\(token)?u=\(CastHttpProxy.base64UrlEncode(Data(target.utf8)))&s=\(signature(target))"
        }

        func signature(_ target: String) -> String {
            let code = HMAC<SHA256>.authenticationCode(for: Data(target.utf8), using: key)
            return CastHttpProxy.base64UrlEncode(Data(code))
        }

        func headers(for url: URL?) -> [String: String] {
            guard url?.host != host else { return headers }
            return headers.filter { !["authorization", "cookie"].contains($0.key.lowercased()) }
        }
    }

    private let stateLock = NSLock()
    private var source: Source?
    private var listenFd: Int32 = -1

    private let contextLock = NSLock()
    private var contexts: [ObjectIdentifier: RequestContext] = [:]

    deinit { stop() }

    func address(for url: String, headersJson: String, access: CastServerAccess) -> String? {
        stop()
        let headers = AirPlayMediaSupport.headers(headersJson).filter { $0.key.caseInsensitiveCompare("Range") != .orderedSame }
        guard !headers.isEmpty, let token = CastMediaServer.randomToken(), let ip = CastMediaServer.wifiAddress(),
              let (fd, port) = Self.listen(on: ip) else { return nil }
        let source = Source(
            token: token,
            key: SymmetricKey(size: .bits256),
            headers: headers,
            host: URL(string: url)?.host,
            access: access,
            ip: ip,
            port: port
        )
        stateLock.lock()
        self.source = source
        listenFd = fd
        stateLock.unlock()
        Thread.detachNewThread { [weak self] in Self.acceptLoop(fd) { self?.serve($0) } }
        return source.address(for: url)
    }

    func stop() {
        stateLock.lock()
        let fd = listenFd
        listenFd = -1
        source = nil
        stateLock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private static func listen(on ip: String) -> (Int32, UInt16)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr(ip)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isReady = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && Darwin.listen(fd, 16) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard isReady else {
            close(fd)
            return nil
        }
        return (fd, UInt16(bigEndian: address.sin_port))
    }

    private static func acceptLoop(_ fd: Int32, _ serve: @escaping (Int32) -> Void) {
        while true {
            let client = accept(fd, nil, nil)
            guard client >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            DispatchQueue.global().async { serve(client) }
        }
    }

    private static func allows(_ access: CastServerAccess, _ fd: Int32) -> Bool {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &length) }
        }
        let bytes = withUnsafeBytes(of: address.sin_addr) { Data($0) }
        guard status == 0, let host = IPv4Address(bytes) else { return false }
        return access.allows(.hostPort(host: .ipv4(host), port: .any))
    }

    private func serve(_ clientFd: Int32) {
        // Darwin raises SIGPIPE on write to a peer that hung up; suppress it per-socket.
        var on: Int32 = 1
        setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        guard let request = readRequest(clientFd) else {
            writeSimpleStatus(clientFd, 400)
            close(clientFd)
            return
        }
        if request.method.caseInsensitiveCompare("OPTIONS") == .orderedSame {
            writeSimpleStatus(clientFd, 204) // CORS preflight
            close(clientFd)
            return
        }

        stateLock.lock()
        let source = source
        stateLock.unlock()
        let parts = request.path.split(separator: "?", maxSplits: 1).map(String.init)
        let query = (parts.count == 2 ? parts[1] : "").split(separator: "&")
        func value(_ name: String) -> String? {
            query.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
        }
        guard let source, Self.allows(source.access, clientFd), parts.first == "/\(source.token)",
              let target = value("u").flatMap(Self.base64UrlDecode), value("s") == source.signature(target) else {
            writeSimpleStatus(clientFd, 404)
            close(clientFd)
            return
        }
        relay(method: request.method, target: target, source: source, clientRange: request.headers["range"], clientFd: clientFd)
    }

    private func relay(method: String, target: String, source: Source, clientRange: String?, clientFd: Int32) {
        guard let url = URL(string: target) else {
            writeSimpleStatus(clientFd, 502)
            close(clientFd)
            return
        }
        let isHead = method.caseInsensitiveCompare("HEAD") == .orderedSame
        var request = URLRequest(url: url)
        request.httpMethod = isHead ? "HEAD" : "GET"
        for (key, value) in source.headers(for: url) { request.setValue(value, forHTTPHeaderField: key) }
        if let clientRange { request.setValue(clientRange, forHTTPHeaderField: "Range") }

        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1 // preserve per-task body ordering
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 6 * 60 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)

        let context = RequestContext(clientFd: clientFd, isHead: isHead, target: target, source: source)
        contextLock.lock()
        contexts[ObjectIdentifier(session)] = context
        contextLock.unlock()

        session.dataTask(with: request).resume()
        context.done.wait() // delegate writes the response, closes the fd and signals when done
    }

    private func context(for session: URLSession) -> RequestContext? {
        contextLock.lock(); defer { contextLock.unlock() }
        return contexts[ObjectIdentifier(session)]
    }

    private func removeContext(for session: URLSession) -> RequestContext? {
        contextLock.lock(); defer { contextLock.unlock() }
        return contexts.removeValue(forKey: ObjectIdentifier(session))
    }

    private static func rewriteHlsManifest(_ body: String, baseUrl: String, source proxy: Source) -> String {
        let uriRegex = try? NSRegularExpression(pattern: "URI=\"([^\"]*)\"")
        return body.components(separatedBy: "\n").map { rawLine -> String in
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.hasPrefix("#") {
                // Tag lines: rewrite any embedded URI="..." (EXT-X-KEY, EXT-X-MAP, EXT-X-MEDIA, ...).
                guard let uriRegex else { return line }
                let source = line as NSString
                var result = line
                let matches = uriRegex.matches(in: line, range: NSRange(location: 0, length: source.length))
                // Apply right-to-left so earlier match ranges stay valid against the original string.
                for match in matches.reversed() {
                    let original = source.substring(with: match.range(at: 1))
                    let proxied = proxy.address(for: resolve(base: baseUrl, ref: original))
                    result = (result as NSString).replacingCharacters(in: match.range, with: "URI=\"\(proxied)\"")
                }
                return result
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return line }
            // Bare URI lines: variant playlists and media segments.
            return proxy.address(for: resolve(base: baseUrl, ref: trimmed))
        }.joined(separator: "\n")
    }

    private static func resolve(base: String, ref: String) -> String {
        let lower = ref.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return ref }
        if let baseURL = URL(string: base), let resolved = URL(string: ref, relativeTo: baseURL) {
            return resolved.absoluteString
        }
        return ref
    }

    private static func looksLikeHls(url: String, contentType: String?) -> Bool {
        let type = (contentType ?? "").lowercased()
        if type.contains("mpegurl") { return true } // x-mpegURL, vnd.apple.mpegurl
        if !type.isEmpty { return false } // a concrete non-HLS type (segment, dash, mp4) is authoritative
        let path = url.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? url
        return path.lowercased().hasSuffix(".m3u8")
    }

    private struct ParsedRequest {
        let method: String
        let path: String
        let headers: [String: String]
    }

    private func readRequest(_ fd: Int32) -> ParsedRequest? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        let terminator = Data("\r\n\r\n".utf8)
        while true {
            let read = recv(fd, &buffer, buffer.count, 0)
            if read <= 0 { return nil }
            data.append(contentsOf: buffer[0..<read])
            if let range = data.range(of: terminator) {
                return parseRequest(data.subdata(in: data.startIndex..<range.lowerBound))
            }
            if data.count > 65_536 { return nil } // header section too large
        }
    }

    private func parseRequest(_ data: Data) -> ParsedRequest? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { headers[key] = value }
        }
        return ParsedRequest(method: parts[0], path: parts[1], headers: headers)
    }

    private func writeHead(_ fd: Int32, _ code: Int, _ headers: [String: String]) {
        var response = "HTTP/1.1 \(code) \(Self.reasonPhrase(code))\r\n"
        for (key, value) in headers { response += "\(key): \(value)\r\n" }
        // Let the receiver's player (a different origin) read every response.
        response += "Access-Control-Allow-Origin: *\r\n"
        response += "Access-Control-Allow-Methods: GET, HEAD, OPTIONS\r\n"
        response += "Access-Control-Allow-Headers: *\r\n"
        response += "Access-Control-Expose-Headers: *\r\n"
        response += "Connection: close\r\n\r\n"
        writeAll(fd, Data(response.utf8))
    }

    private func writeSimpleStatus(_ fd: Int32, _ code: Int) {
        writeHead(fd, code, ["Content-Length": "0"])
    }

    @discardableResult
    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        return data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = data.count
            while remaining > 0 {
                let sent = send(fd, pointer, remaining, 0)
                if sent <= 0 { return false }
                remaining -= sent
                pointer = pointer + sent
            }
            return true
        }
    }

    fileprivate static func base64UrlEncode(_ value: Data) -> String {
        value.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64UrlDecode(_ value: String) -> String? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func reasonPhrase(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        case 502: return "Bad Gateway"
        default: return "OK"
        }
    }

    private final class RequestContext {
        let clientFd: Int32
        let isHead: Bool
        let target: String
        let source: Source
        var isHls = false
        var buffer = Data()
        var headersWritten = false
        let done = DispatchSemaphore(value: 0)

        init(clientFd: Int32, isHead: Bool, target: String, source: Source) {
            self.clientFd = clientFd
            self.isHead = isHead
            self.target = target
            self.source = source
        }
    }
}

extension CastHttpProxy: URLSessionDataDelegate {

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let context = context(for: session) else { completionHandler(.cancel); return }
        let http = response as? HTTPURLResponse
        let contentType = http?.value(forHTTPHeaderField: "Content-Type")
        context.isHls = Self.looksLikeHls(url: context.target, contentType: contentType)

        if context.isHls && !context.isHead {
            completionHandler(.allow) // buffer the manifest, rewrite on completion
            return
        }

        var head: [String: String] = [:]
        if let contentType { head["Content-Type"] = contentType }
        if let length = http?.value(forHTTPHeaderField: "Content-Length") { head["Content-Length"] = length }
        if let contentRange = http?.value(forHTTPHeaderField: "Content-Range") { head["Content-Range"] = contentRange }
        head["Accept-Ranges"] = http?.value(forHTTPHeaderField: "Accept-Ranges") ?? "bytes"
        writeHead(context.clientFd, http?.statusCode ?? 200, head)
        context.headersWritten = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let context = context(for: session) else { return }
        if context.isHls && !context.isHead {
            context.buffer.append(data)
        } else if !writeAll(context.clientFd, data) {
            dataTask.cancel() // receiver hung up; stop pulling from upstream
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        guard let context = removeContext(for: session) else { return }
        if context.isHls && !context.isHead && error == nil {
            let body: Data
            if let manifest = String(data: context.buffer, encoding: .utf8) {
                let base = task.currentRequest?.url?.absoluteString ?? context.target
                let rewritten = Self.rewriteHlsManifest(manifest, baseUrl: base, source: context.source)
                body = rewritten.data(using: .utf8) ?? context.buffer
            } else {
                body = context.buffer
            }
            writeHead(context.clientFd, 200, [
                "Content-Type": "application/vnd.apple.mpegurl",
                "Content-Length": "\(body.count)",
                "Cache-Control": "no-cache",
            ])
            writeAll(context.clientFd, body)
        } else if !context.headersWritten && error != nil {
            writeSimpleStatus(context.clientFd, 502)
        }
        close(context.clientFd)
        context.done.signal()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let context = context(for: session) else { completionHandler(request); return }
        var redirected = request
        for key in context.source.headers.keys { redirected.setValue(nil, forHTTPHeaderField: key) }
        context.source.headers(for: request.url).forEach { redirected.setValue($1, forHTTPHeaderField: $0) }
        completionHandler(redirected)
    }
}
