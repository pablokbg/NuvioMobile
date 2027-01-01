import Foundation
import Network
import Security

final class CastHLSServer: CastLocalServer {
    private struct Slot {
        let subtitles: CastSubtitles?
        let style: CastSubtitleStyle
    }

    static let subtitleSlots = 12
    private static let bytesKept = 110_000_000
    private static let attempts = 4
    private static let maximumConnections = 16
    private static let closingTime: TimeInterval = 10
    static let openingSilence: TimeInterval = 15
    static let playingSilence: TimeInterval = 8
    private static let heldMs: Int64 = 2_000
    private static let maximumHeaderBytes = 16_384

    private let queue = DispatchQueue(label: "com.nuvio.cast.hls-server")
    private let production = DispatchQueue(label: "com.nuvio.cast.hls-production", qos: .userInitiated)
    private let remuxer: CastRemuxer
    private var listsSubtitles: Bool
    private var slots: [Slot]
    private var slotChanges = 0
    private let access: CastServerAccess
    let localAddress: String
    private let startMs: Int64
    private let announcesStart: Bool
    private var token: String
    private var port: UInt16?
    private var subtitleFiles: CastSubtitleDelivery?
    private var listener: CastListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var segments: [Int: Data] = [:]
    private var waiting: [Int: [NWConnection]] = [:] { didSet { reportSupply() } }
    private var requestedAt: [ObjectIdentifier: TimeInterval] = [:]
    private var target: Int?
    private var delivered: Int?
    private var deliveredAt: TimeInterval?
    private var memory = CastReceiverMemory()
    private var complete: Set<Int> = []
    private var needsKeyframe: Set<Int> = []
    private static let chunkBytes = 524_288
    private var isProducing = false
    private var delivery = CastDelivery()
    private var lastContact: TimeInterval? { didSet { CastPulse.shared.contacted() } }
    private var transfers: [ObjectIdentifier: Int] = [:] { didSet { reportSupply() } }
    private var headRequests: Set<ObjectIdentifier> = []

    init?(
        remuxer: CastRemuxer,
        subtitles: CastSubtitles? = nil,
        listsSubtitles: Bool = false,
        subtitleStyle: CastSubtitleStyle = .standard,
        subtitleFiles: CastSubtitleDelivery? = nil,
        startMs: Int64 = 0,
        announcesStart: Bool = false,
        access: CastServerAccess,
        localAddress: String
    ) {
        guard let token = CastMediaServer.randomToken() else { return nil }
        self.remuxer = remuxer
        self.listsSubtitles = listsSubtitles
        slots = Array(repeating: Slot(subtitles: subtitles, style: subtitleStyle), count: Self.subtitleSlots)
        self.subtitleFiles = subtitleFiles
        self.startMs = startMs
        self.announcesStart = announcesStart
        self.access = access
        self.localAddress = localAddress
        self.token = token
    }

    func start(completion: @escaping (String?) -> Void) {
        queue.async { [self] in
            let listener = CastListener(address: localAddress, queue: queue) { [weak self] in self?.accept($0) }
            self.listener = listener
            listener.start { [weak self] port in
                guard let self else { return }
                self.port = port
                completion(self.address)
            }
            target = remuxer.plan.index(atMs: startMs)
            produceNext()
        }
    }

    private var address: String? { port.map { "http://\(localAddress):\($0)/\(token)/master.m3u8" } }

    func replaceSubtitleFiles(_ files: CastSubtitleDelivery) -> String? {
        queue.sync {
            guard listener != nil, let token = CastMediaServer.randomToken() else { return nil }
            self.token = token
            subtitleFiles = files
            return address
        }
    }

    func isMissingSubtitles(at positionMs: Int64) -> Bool {
        queue.sync { subtitleFiles }?.isMissingCues(at: positionMs) ?? false
    }

    func restyle(_ style: CastSubtitleStyle) -> Int {
        queue.sync {
            let subtitles = slots[slotChanges % Self.subtitleSlots].subtitles
            slotChanges += 1
            let slot = slotChanges % Self.subtitleSlots
            slots[slot] = Slot(subtitles: subtitles, style: style)
            return slot
        }
    }

    func replaceSubtitles(_ subtitles: CastSubtitles) -> Int? {
        queue.sync {
            guard listsSubtitles, slotChanges + 1 < Self.subtitleSlots else { return nil }
            slots[slotChanges].subtitles?.cancel()
            slotChanges += 1
            slots[slotChanges] = Slot(subtitles: subtitles, style: .standard)
            return slotChanges
        }
    }

    var isTooSlow: Bool { queue.sync { delivery.isTooSlow(now: ProcessInfo.processInfo.systemUptime) } }

    func isReceiverFull(at positionMs: Int64, silence: TimeInterval) -> Bool {
        queue.sync {
            guard let delivered, let deliveredAt, delivered + 1 < remuxer.plan.count else { return false }
            return waiting.isEmpty && transfers.isEmpty && CastRecovery.now - deliveredAt > silence &&
                remuxer.plan.milliseconds(of: delivered).end - positionMs > Self.heldMs
        }
    }

    func nextStartMs(after positionMs: Int64) -> Int64? { remuxer.plan.nextStartMs(after: positionMs) }

    func needsReload(from positionMs: Int64, to targetMs: Int64) -> Bool {
        queue.sync {
            guard let delivered else { return false }
            return memory.needsReload(plan: remuxer.plan, delivered: delivered, from: positionMs, to: targetMs)
        }
    }

    var hasMoved: Bool { CastMediaServer.hasMoved(from: localAddress) }

    var isUnreachable: Bool {
        queue.sync { waiting.isEmpty && lastContact.map { CastRecovery.now - $0 > CastRecovery.contactMemory } ?? true }
    }

    func startMs(near positionMs: Int64) -> Int64 { remuxer.plan.startMs(near: positionMs) }

    var receiverBitsPerSecond: Int64 {
        queue.sync { delivery.bitsPerSecond(now: ProcessInfo.processInfo.systemUptime) }
    }

    func hideSubtitles() { queue.sync { listsSubtitles = false } }

    func stop(keepsSubtitles: Bool) {
        remuxer.cancel()
        queue.async { [self] in
            if !keepsSubtitles { subtitleFiles?.cancel() }
            slots.forEach { $0.subtitles?.cancel() }
            listener?.cancel()
            listener = nil
            target = nil
            waiting.removeAll()
            segments.removeAll()
            connections.values.forEach { $0.cancel() }
            connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, connections.count < Self.maximumConnections, access.allows(connection.endpoint) else {
            connection.cancel()
            return
        }
        lastContact = CastRecovery.now
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed:
                connection?.cancel()
                self?.forget(id)
            case .cancelled:
                self?.forget(id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func forget(_ id: ObjectIdentifier) {
        connections[id] = nil
        requestedAt[id] = nil
        headRequests.remove(id)
        if let transfer = transfers.removeValue(forKey: id) { delivery.dropped(transfer) }
        for (index, list) in waiting {
            let remaining = list.filter { ObjectIdentifier($0) != id }
            waiting[index] = remaining.isEmpty ? nil : remaining
        }
    }

    private func read(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let buffer = received + (data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                handle(String(decoding: buffer[..<end.lowerBound], as: UTF8.self), connection)
            } else if isComplete || error != nil || buffer.count > Self.maximumHeaderBytes {
                connection.cancel()
            } else {
                read(connection, buffer)
            }
        }
    }

    private func handle(_ header: String, _ connection: NWConnection) {
        let request = header.components(separatedBy: "\r\n")[0].split(separator: " ")
        let prefix = "/\(token)/"
        guard request.count == 3, request[1].hasPrefix(prefix) else {
            respond(connection, "404 Not Found")
            return
        }
        guard request[0] != "OPTIONS" else {
            respond(connection, "204 No Content")
            return
        }
        let name = String(request[1].dropFirst(prefix.count))
        let isHead = request[0] == "HEAD" && !name.hasSuffix(".m4s") && !name.hasSuffix(".vtt")
        guard request[0] == "GET" || isHead else {
            respond(connection, "405 Method Not Allowed")
            return
        }
        if isHead { headRequests.insert(ObjectIdentifier(connection)) }
        switch name {
        case "master.m3u8":
            respond(connection, "200 OK", "application/vnd.apple.mpegurl", Data(masterPlaylist.utf8))
        case "master.srt", "master.ass":
            let format = String(name.suffix(3))
            guard let subtitleFiles else {
                respond(connection, "404 Not Found")
                return
            }
            subtitleFiles.file(format) { [weak self] body in
                self?.queue.async {
                    guard let body else {
                        self?.respond(connection, "404 Not Found")
                        return
                    }
                    self?.respond(connection, "200 OK", "text/\(format); charset=utf-8", body)
                }
            }
        case "media.m3u8":
            memory.reset()
            respond(connection, "200 OK", "application/vnd.apple.mpegurl", Data(remuxer.plan.mediaPlaylist.utf8))
        case "init.mp4":
            respond(connection, "200 OK", "video/mp4", remuxer.initialization)
        case let name where name.hasPrefix("subtitles") && name.hasSuffix(".m3u8"):
            guard listsSubtitles, let slot = slot(name.dropFirst(9).dropLast(5)) else {
                respond(connection, "404 Not Found")
                return
            }
            respond(connection, "200 OK", "application/vnd.apple.mpegurl", Data(remuxer.plan.subtitlePlaylist(slot: slot).utf8))
        case let name where name.hasSuffix(".vtt"):
            let parts = name.dropLast(4).split(separator: "-")
            guard listsSubtitles, parts.count == 2, let slot = slot(parts[0]),
                  let index = Int(parts[1]), (0..<remuxer.plan.count).contains(index) else {
                respond(connection, "404 Not Found")
                return
            }
            let span = remuxer.plan.milliseconds(of: index)
            let style = slots[slot].style
            guard let subtitles = slots[slot].subtitles else {
                respond(connection, [], style)
                return
            }
            subtitles.overlapping(startMs: span.start, endMs: span.end) { [weak self] in
                self?.respond(connection, $0, style)
            }
        default:
            guard name.hasSuffix(".m4s"), let index = Int(name.dropLast(4)), (0..<remuxer.plan.count).contains(index) else {
                respond(connection, "404 Not Found")
                return
            }
            deliver(index, connection)
        }
    }

    private var masterPlaylist: String {
        let start = announcesStart && startMs > 0 ? "#EXT-X-START:TIME-OFFSET=\(startMs / 1000)\n" : ""
        let playlist = remuxer.masterPlaylist.replacingOccurrences(
            of: "#EXT-X-INDEPENDENT-SEGMENTS\n",
            with: (remuxer.plan.isIndependent ? "#EXT-X-INDEPENDENT-SEGMENTS\n" : "") + start
        )
        guard listsSubtitles else { return playlist }
        let language = slots[0].subtitles?.language ?? "und"
        return CastInitialization.addingSubtitles(to: playlist, language: language, slots: Self.subtitleSlots)
    }

    private func slot(_ value: Substring) -> Int? {
        Int(value).flatMap { slots.indices.contains($0) ? $0 : nil }
    }

    private func respond(_ connection: NWConnection, _ cues: [CastSubtitleCue], _ style: CastSubtitleStyle) {
        queue.async { [weak self] in
            let text = CastSubtitleFormat.webVTT(cues, style: style)
            self?.respond(connection, "200 OK", "text/vtt; charset=utf-8", Data(text.utf8))
        }
    }

    private func deliver(_ index: Int, _ connection: NWConnection) {
        target = index
        requestedAt[ObjectIdentifier(connection)] = ProcessInfo.processInfo.systemUptime
        let isContinuing = delivered.map { $0 + 1 == index } ?? false
        if !isContinuing, !remuxer.plan.isIndependent(index), segments[index] == nil || !complete.contains(index) {
            segments[index] = nil
            needsKeyframe.insert(index)
        }
        delivered = index
        deliveredAt = nil
        if let data = segments[index] {
            send(index, data, connection)
        } else {
            waiting[index, default: []].append(connection)
        }
        produceNext()
    }

    private func produceNext() {
        guard !isProducing, listener != nil, let index = nextIndex() else { return }
        isProducing = true
        let isComplete = needsKeyframe.remove(index) != nil
        production.async { [weak self] in
            guard let self else { return }
            let data = segment(index, fromKeyframe: isComplete)
            self.queue.async { self.finish(index, data, isComplete) }
        }
    }

    private func segment(_ index: Int, fromKeyframe: Bool) -> Data? {
        var attempt = 1
        var hasNoted = false
        while !remuxer.isCancelled {
            if let data = try? remuxer.segment(index, fromKeyframe: fromKeyframe) { return data }
            let hasNetwork = CastMediaServer.wifiAddress() != nil
            if hasNetwork || !hasNoted { CastDiary.note("NuvioCast: segment failed (attempt %ld, wifi %d)", attempt, hasNetwork ? 1 : 0) }
            hasNoted = true
            guard !hasNetwork || attempt < Self.attempts else { break }
            Thread.sleep(forTimeInterval: hasNetwork ? TimeInterval(attempt) : 1)
            if hasNetwork { attempt += 1 }
            remuxer.reopen()
        }
        return nil
    }

    private func send(_ index: Int, _ data: Data, _ connection: NWConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        let id = ObjectIdentifier(connection)
        let requested = requestedAt[id] ?? now
        let start = remuxer.plan.starts[complete.contains(index) ? remuxer.plan.keyframe(before: index) : index]
        let media = TimeInterval(remuxer.plan.end(of: index) - start) / TimeInterval(HLSSegmentPlan.timescale)
        let transfer = delivery.started(media: media, bytes: data.count, now: now)
        transfers[id] = transfer
        respond(connection, "200 OK", "video/iso.segment", data) { [weak self] in
            guard let self else { return }
            delivery.finished(transfer, requested: requested, now: ProcessInfo.processInfo.systemUptime)
            transfers[id] = nil
        } onReceived: { [weak self] in
            guard let self else { return }
            memory.hold(index, bytes: data.count)
            if delivered == index { deliveredAt = CastRecovery.now }
        }
    }

    private func finish(_ index: Int, _ data: Data?, _ isComplete: Bool) {
        isProducing = false
        guard isComplete || !needsKeyframe.contains(index) else {
            produceNext()
            return
        }
        let connections = waiting.removeValue(forKey: index) ?? []
        if let data, listener != nil {
            segments[index] = data
            if isComplete { complete.insert(index) } else { complete.remove(index) }
            connections.forEach { send(index, data, $0) }
            trim()
        } else {
            connections.forEach { respond($0, "503 Service Unavailable") }
            if waiting.isEmpty { target = nil }
        }
        produceNext()
    }

    private func nextIndex() -> Int? {
        if let target, waiting[target] != nil, segments[target] == nil { return target }
        if let pending = waiting.keys.min() { return pending }
        guard let target else { return nil }
        var bytes = 0
        for index in target..<remuxer.plan.count {
            let distance = remuxer.plan.starts[index] - remuxer.plan.starts[target]
            let seconds = TimeInterval(distance) / TimeInterval(HLSSegmentPlan.timescale)
            if index > target + 1, !CastReadAhead.allows(seconds: seconds, bytes: bytes) { return nil }
            guard let data = segments[index] else { return index }
            bytes += data.count
        }
        return nil
    }

    private func reportSupply() {
        CastPulse.shared.supply = waiting.isEmpty ? (transfers.isEmpty ? .idle : .sending) : .preparing
    }

    private func trim() {
        guard let target else { return }
        var ahead = target
        while segments[ahead] != nil { ahead += 1 }
        var bytes = (target..<ahead).reduce(0) { $0 + (segments[$1]?.count ?? 0) }
        for index in segments.keys.sorted(by: >) where !(target..<ahead).contains(index) {
            bytes += segments[index]?.count ?? 0
            if index > target || bytes > Self.bytesKept { segments[index] = nil }
        }
    }

    private func respond(
        _ connection: NWConnection,
        _ status: String,
        _ type: String? = nil,
        _ body: Data = Data(),
        onSent: @escaping () -> Void = {},
        onReceived: @escaping () -> Void = {}
    ) {
        var lines = [
            "HTTP/1.1 \(status)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, OPTIONS",
            "Access-Control-Allow-Headers: *",
            "Access-Control-Allow-Private-Network: true",
            "Cache-Control: no-store",
            "transferMode.dlna.org: Streaming",
            "Connection: close",
        ]
        if let type { lines.append("Content-Type: \(type)") }
        let head = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        guard headRequests.remove(ObjectIdentifier(connection)) == nil else {
            connection.send(
                content: head,
                contentContext: .finalMessage,
                isComplete: true,
                completion: .contentProcessed { [weak self, weak connection] _ in
                    if let connection { self?.close(connection) }
                }
            )
            return
        }
        connection.send(content: head, contentContext: .finalMessage, isComplete: false, completion: .contentProcessed { _ in })
        var offset = body.startIndex
        repeat {
            let end = min(offset + Self.chunkBytes, body.endIndex)
            let isLast = end == body.endIndex
            connection.send(
                content: body[offset..<end],
                contentContext: .finalMessage,
                isComplete: isLast,
                completion: .contentProcessed { [weak self, weak connection] error in
                    if error != nil {
                        connection?.cancel()
                        return
                    }
                    self?.lastContact = CastRecovery.now
                    guard isLast else { return }
                    onSent()
                    if let connection { self?.close(connection, onReceived) }
                }
            )
            offset = end
        } while offset < body.endIndex
    }

    private func close(_ connection: NWConnection, _ onReceived: @escaping () -> Void = {}) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak connection] _, _, isComplete, error in
            if isComplete || error == .posix(.ECONNRESET) { onReceived() }
            connection?.cancel()
        }
        queue.asyncAfter(deadline: .now() + Self.closingTime) { connection.cancel() }
    }
}
