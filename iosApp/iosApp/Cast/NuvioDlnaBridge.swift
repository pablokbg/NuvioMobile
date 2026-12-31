import Foundation
import Network
import ComposeApp

enum NuvioDlnaRegistration {
    static func register() {
        NuvioDlnaBridgeFactory.shared.registerFactory(creator: NuvioDlnaBridgeCreatorImpl())
    }
}

final class NuvioDlnaBridgeCreatorImpl: NSObject, NuvioCastBridgeCreator {
    func createBridge() -> any NuvioCastBridge {
        return CastNowPlayingBridge(wrapping: NuvioDlnaBridgeImpl())
    }
}

private struct DlnaRenderer {
    let udn: String
    let name: String
    let controlURL: URL
    let descriptionUrl: String
}

private struct DlnaMedia {
    let source: CastMediaSource
    let title: String
    let subtitles: CastSubtitles?
}

final class NuvioDlnaBridgeImpl: NSObject, NuvioCastBridge {

    private weak var listenerRef: CastBridgeListener?
    private let queue = DispatchQueue(label: "com.nuvio.dlna")
    private let session = URLSession(configuration: .default)
    private let descriptionSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        return URLSession(configuration: configuration)
    }()
    private var pendingDescriptions: Set<String> = []
    private var searchTicks = 0
    private var isPicking = false
    private var isWatching = false
    private var lastSeen: [String: TimeInterval] = [:]
    private static let expiry: TimeInterval = 20
    private static let busyError = "701"
    private static let startTimeout: TimeInterval = 45
    private static let retryTimeout: TimeInterval = 20
    private static let silenceLimit: TimeInterval = 60
    private static let earlyStopMs: Int64 = 10_000
    private static let quietTime: TimeInterval = 10
    private static let frozenTime: TimeInterval = 5
    private static let lostTime: TimeInterval = 12
    private static let longestStillTime: TimeInterval = 60
    private static let movedTime: TimeInterval = 3
    private static let lookupInterval: TimeInterval = 8
    private static let starvedTime: TimeInterval = 15
    private static let replacementTimeout: TimeInterval = 40
    private static let staleErrorTime: TimeInterval = 2
    private static let sweepBatch = 64
    private var sweep: [String] = []
    private let portProbe = DlnaPortProbe()
    private var probedAt: [String: TimeInterval] = [:]
    private var lookedUpAt: TimeInterval = 0
    private var probeInterval: TimeInterval { isPicking ? 15 : 60 }
    private static let gateway = "InternetGatewayDevice"

    private var group: NWConnectionGroup?
    private var renderers: [DlnaRenderer] = []
    private var connected: DlnaRenderer?
    private var casting = false
    private var positionMs: Int64 = 0
    private var durationMs: Int64 = 0
    private var playing = false
    private var buffering = false
    private var pollTimer: DispatchSourceTimer?
    private var searchTimer: DispatchSourceTimer?
    private var server: CastLocalServer?
    private let conversion = DispatchQueue(label: "com.nuvio.cast.dlna-conversion", qos: .userInitiated)
    private var cancelConversion: (() -> Void)?
    private var rejectsPlaylists = false
    private var media: DlnaMedia?
    private var subtitleStyle = CastSubtitleStyle.standard
    private var needsRestyle = false
    private let keepAlive = CastKeepAlive()
    private lazy var searcher = SsdpSearcher(queue: queue) { [weak self] in self?.handleSsdp($0) }
    private var loadId = 0
    private var hasPlayed = false
    private var stoppedPolls = 0
    private var pendingSeek: DlnaSeek?
    private var isSeeking = false
    private var isPaused = false
    private var loadingSince: TimeInterval = 0
    private var answeredAt: TimeInterval = 0
    private var starvedAt: TimeInterval?
    private var playedMs: Int64 = 0
    private var stall = CastStall()
    private var clock = DlnaClock()
    private var recovery = CastRecovery()
    private var isResuming = false
    private var reload: ((Int64) -> Void)?
    private var hasReportedSlowness = false
    private var proxy: CastHttpProxy?

    private let ssdpHost = SsdpSearcher.group
    private let ssdpPort: UInt16 = 1900
    private let avTransport = "urn:schemas-upnp-org:service:AVTransport:1"
    private let mediaRenderer = "urn:schemas-upnp-org:device:MediaRenderer:1"
    private let rootDevice = "upnp:rootdevice"
    private let dlnaPrefix = "dlna::"

    func setListener(listener: CastBridgeListener?) {
        self.listenerRef = listener
    }

    private func notifyChanged() {
        DispatchQueue.main.async { [weak self] in self?.listenerRef?.onCastStateChanged() }
    }

    func startDiscovery() {
        queue.async { [weak self] in
            self?.isPicking = true
            self?.startSsdp()
        }
    }

    func stopDiscovery() {
        queue.async { [weak self] in
            self?.isPicking = false
            self?.stopSsdpIfUnused()
        }
    }

    func watchReceivers(enabled: Bool) {
        queue.async { [weak self] in
            guard let self, self.isWatching != enabled else { return }
            self.isWatching = enabled
            if enabled {
                if !self.isPicking { self.startSsdp() }
            } else {
                self.stopSsdpIfUnused()
            }
        }
    }

    private func stopSsdpIfUnused() {
        if !isPicking, !isWatching { stopSsdp() }
    }

    private func stopSsdp() {
        searchTimer?.cancel()
        searchTimer = nil
        AirPlayReceiverBrowser.shared.stop()
        searcher.stop()
        group?.cancel()
        group = nil
    }

    private func startSearchTimer() {
        searchTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        searchTicks = 0
        timer.schedule(deadline: .now(), repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.searchTick() }
        searchTimer = timer
        timer.resume()
    }

    private func startSsdp() {
        AirPlayReceiverBrowser.shared.start()
        startSearchTimer()
        guard group == nil, let port = NWEndpoint.Port(rawValue: ssdpPort) else { return }
        do {
            let multicast = try NWMulticastGroup(for: [.hostPort(host: NWEndpoint.Host(ssdpHost), port: port)])
            let group = NWConnectionGroup(with: multicast, using: .udp)
            group.setReceiveHandler(maximumMessageSize: 65535, rejectOversizedMessages: false) { [weak self] _, content, _ in
                guard let self, let data = content, let text = String(data: data, encoding: .utf8) else { return }
                self.queue.async { self.handleSsdp(text) }
            }
            group.stateUpdateHandler = { state in
                switch state {
                case .waiting(let error), .failed(let error):
                    CastDiary.note("NuvioCastDlna: discovery blocked: %@", error.debugDescription)
                default:
                    break
                }
            }
            self.group = group
            group.start(queue: queue)
        } catch {
            CastDiary.note("NuvioCastDlna: multicast unavailable (%ld)", (error as NSError).code)
        }
    }

    private func searchTick() {
        defer { searchTicks += 1 }
        if searchTicks < 8 || searchTicks.isMultiple(of: isPicking ? 2 : 16) { sendMSearch() }
        sweepNeighbours()
        AirPlayReceiverBrowser.shared.dlnaHosts.forEach(probe)
        removeExpired()
    }

    private func sweepNeighbours() {
        guard isPicking || connected == nil else { return }
        if Self.isSweepDue(tick: searchTicks, isPicking: isPicking) {
            let isNeeded = renderers.isEmpty || searcher.isMulticastBlocked
            sweep = isNeeded ? CastLocalNetwork.wifi()?.neighbours ?? [] : []
        }
        for host in sweep.prefix(Self.sweepBatch) {
            searcher.search(target: mediaRenderer, host: host, port: ssdpPort)
            searcher.search(target: rootDevice, host: host, port: ssdpPort)
        }
        sweep.removeFirst(min(Self.sweepBatch, sweep.count))
        guard searchTicks.isMultiple(of: 16) else { return }
        renderers.forEach { fetchRenderer($0.descriptionUrl) }
    }

    static func isSweepDue(tick: Int, isPicking: Bool) -> Bool {
        let opening = isPicking ? [0, 6, 16, 32] : [0, 6]
        return opening.contains(tick) || tick.isMultiple(of: isPicking ? 80 : 240)
    }

    private func probe(_ host: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard searcher.isMulticastBlocked || searchTicks > 8, !renderers.contains(where: { $0.controlURL.host == host }),
              now - (probedAt[host] ?? -probeInterval) >= probeInterval else { return }
        probedAt[host] = now
        portProbe.openPorts(host: host) { [weak self] ports in
            self?.queue.async { ports.forEach { self?.fetchRenderer("http://\(host):\($0)/", canProbe: false) } }
        }
    }

    private func removeExpired() {
        let now = ProcessInfo.processInfo.systemUptime
        guard searchTicks > 80 else { return }
        let count = renderers.count
        renderers.removeAll { $0.udn != connected?.udn && now - (lastSeen[$0.udn] ?? 0) > Self.expiry }
        if renderers.count != count { notifyChanged() }
    }

    private func sendMSearch() {
        for target in [mediaRenderer, avTransport] {
            searcher.search(target: target, host: ssdpHost, port: ssdpPort)
        }
    }

    private func handleSsdp(_ response: String) {
        guard let location = headerValue(response, "LOCATION") else { return }
        fetchRenderer(location)
    }

    private func fetchRenderer(_ descriptionUrl: String, canProbe: Bool = true) {
        guard let url = URL(string: descriptionUrl), pendingDescriptions.insert(descriptionUrl).inserted else { return }
        descriptionSession.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            self.queue.async {
                self.pendingDescriptions.remove(descriptionUrl)
                let xml = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                guard let controlPath = self.findAvTransportControlUrl(xml) else {
                    if canProbe, let host = url.host, !xml.contains(Self.gateway) { self.probe(host) }
                    return
                }
                let udn = (self.extractTag(xml, "UDN")?.trimmingCharacters(in: .whitespacesAndNewlines))
                    .flatMap { $0.isEmpty ? nil : $0 } ?? descriptionUrl
                guard let controlURL = self.resolveURL(descriptionUrl, xml, controlPath) else { return }
                let name = (self.extractTag(xml, "friendlyName")?.trimmingCharacters(in: .whitespacesAndNewlines))
                    .flatMap { $0.isEmpty ? nil : $0 } ?? "DLNA renderer"
                self.lastSeen[udn] = ProcessInfo.processInfo.systemUptime
                let renderer = DlnaRenderer(udn: udn, name: name, controlURL: controlURL, descriptionUrl: descriptionUrl)
                self.follow(renderer)
                if let index = self.renderers.firstIndex(where: { $0.udn == udn }) {
                    if self.renderers[index].controlURL == controlURL { return }
                    self.renderers[index] = renderer
                } else {
                    self.renderers.append(renderer)
                }
                self.notifyChanged()
            }
        }.resume()
    }

    private func follow(_ renderer: DlnaRenderer) {
        guard let connected, connected.udn == renderer.udn, connected.controlURL != renderer.controlURL,
              ProcessInfo.processInfo.systemUptime - answeredAt > Self.movedTime else { return }
        CastDiary.note("NuvioCastDlna: receiver changed address")
        self.connected = renderer
        guard pollTimer != nil else { return }
        startPolling(renderer)
    }

    private func findAvTransportControlUrl(_ xml: String) -> String? {
        var searchRange = xml.startIndex..<xml.endIndex
        while let start = xml.range(of: "<service", range: searchRange),
              let end = xml.range(of: "</service>", range: start.lowerBound..<xml.endIndex) {
            let block = String(xml[start.lowerBound..<end.upperBound])
            if block.contains(avTransport) {
                return extractTag(block, "controlURL")?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            searchRange = end.upperBound..<xml.endIndex
        }
        return nil
    }

    private func resolveURL(_ descriptionUrl: String, _ xml: String, _ path: String) -> URL? {
        if path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://") {
            return URL(string: path)
        }
        let base = (extractTag(xml, "URLBase")?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? descriptionUrl
        return URL(string: path, relativeTo: URL(string: base))?.absoluteURL
    }

    // MARK: Device accessors

    func getDeviceCount() -> Int32 { queue.sync { Int32(renderers.count) } }

    func getDeviceId(at: Int32) -> String {
        queue.sync { renderer(at).map { dlnaPrefix + $0.udn } ?? "" }
    }

    func getDeviceName(at: Int32) -> String {
        queue.sync { renderer(at)?.name ?? "" }
    }

    func getDeviceModel(at: Int32) -> String {
        queue.sync { renderer(at) != nil ? "DLNA" : "" }
    }

    func getDeviceAddress(at: Int32) -> String {
        queue.sync { renderer(at)?.controlURL.host ?? "" }
    }

    private func renderer(_ index: Int32) -> DlnaRenderer? {
        guard index >= 0, Int(index) < renderers.count else { return nil }
        return renderers[Int(index)]
    }

    // MARK: Connection

    func connect(deviceId: String) {
        let udn = deviceId.hasPrefix(dlnaPrefix) ? String(deviceId.dropFirst(dlnaPrefix.count)) : deviceId
        queue.async { [weak self] in
            guard let self else { return }
            guard let renderer = self.renderers.first(where: { $0.udn == udn }), renderer.udn != self.connected?.udn else {
                return
            }
            if self.connected != nil { self.endSession() }
            self.connected = renderer
            self.notifyChanged()
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            guard let self, self.connected != nil else { return }
            self.endSession()
        }
    }

    func getConnectionState() -> Int32 {
        queue.sync { connected != nil ? 3 : 1 }
    }

    func getConnectedDeviceId() -> String {
        queue.sync { connected.map { dlnaPrefix + $0.udn } ?? "" }
    }

    func getConnectedDeviceName() -> String {
        queue.sync { connected?.name ?? "" }
    }

    func getConnectedDeviceAddress() -> String {
        queue.sync { connected?.controlURL.host ?? "" }
    }

    // MARK: Media

    func loadMedia(
        url: String,
        title: String,
        subtitle: String,
        posterUrl: String,
        contentType: String,
        startPositionMs: Int64,
        headersJson: String,
        audioTrackIndex: Int32,
        audioLanguage: String,
        subtitleUrl: String,
        subtitleTrackIndex: Int32,
        subtitleLanguage: String,
        subtitleDelayMs: Int32
    ) {
        let choice = CastSubtitleChoice(
            url: subtitleUrl,
            trackIndex: subtitleTrackIndex,
            language: subtitleLanguage,
            delayMs: subtitleDelayMs
        )
        let reload: (Int64) -> Void = { [weak self] positionMs in
            self?.loadMedia(
                url: url,
                title: title,
                subtitle: subtitle,
                posterUrl: posterUrl,
                contentType: contentType,
                startPositionMs: positionMs,
                headersJson: headersJson,
                audioTrackIndex: audioTrackIndex,
                audioLanguage: audioLanguage,
                subtitleUrl: subtitleUrl,
                subtitleTrackIndex: subtitleTrackIndex,
                subtitleLanguage: subtitleLanguage,
                subtitleDelayMs: subtitleDelayMs
            )
        }
        if queue.sync(execute: { connected != nil }) { keepAlive.start() }
        queue.async { [weak self] in
            guard let self, let renderer = self.connected else { return }
            self.loadId += 1
            let current = self.loadId
            self.reload = reload
            if !self.isResuming { self.recovery.startAgain() }
            self.isResuming = false
            self.stopServer()
            self.media = nil
            self.needsRestyle = false
            self.durationMs = 0
            self.casting = true
            self.hasReportedSlowness = false
            self.proxy?.stop()
            self.proxy = nil
            self.beginLoading(at: startPositionMs)
            let subtitles = choice.map {
                CastSubtitles(
                    $0,
                    videoURL: url,
                    headers: AirPlayMediaSupport.headers(headersJson),
                    startMs: startPositionMs,
                    onUnavailable: { [weak self] in self?.reportMissingSubtitles(current) }
                )
            }
            let audio = CastAudioChoice(index: Int(audioTrackIndex), language: audioLanguage)
            self.prepareUrl(url, contentType, headersJson, title, audio, subtitles, renderer, current) { [weak self] resolved in
                self?.queue.async {
                    guard let self, self.loadId == current else { return }
                    guard let resolved else {
                        self.reject()
                        return
                    }
                    let hasSubtitles = subtitles != nil && self.server != nil
                    self.open(resolved.url, resolved.contentType, title, hasSubtitles, renderer, current)
                }
            }
        }
    }

    private func beginLoading(at positionMs: Int64) {
        stopPolling()
        self.positionMs = positionMs
        playing = false
        buffering = true
        hasPlayed = false
        isPaused = false
        stoppedPolls = 0
        playedMs = 0
        loadingSince = ProcessInfo.processInfo.systemUptime
        answeredAt = loadingSince
        starvedAt = nil
        stall.reset()
        clock = DlnaClock()
        pendingSeek = positionMs > 0 ? DlnaSeek(positionMs: positionMs) : nil
        isSeeking = false
        notifyChanged()
    }

    func setSubtitleStyle(
        textColor: Int32,
        backgroundColor: Int32,
        outlineColor: Int32,
        fontSizeSp: Int32,
        bold: Bool,
        bottomOffset: Int32
    ) {
        let style = CastSubtitleStyle(textColor, backgroundColor, outlineColor, fontSizeSp, bold, bottomOffset)
        queue.async { [weak self] in
            guard let self, self.subtitleStyle != style else { return }
            self.subtitleStyle = style
            self.needsRestyle = self.casting
        }
    }

    private func restyleSubtitles(_ renderer: DlnaRenderer) {
        guard playing, pendingSeek == nil, needsRestyle || server?.isMissingSubtitles(at: positionMs) == true else { return }
        needsRestyle = false
        guard let media, let subtitles = media.subtitles else { return }
        if let converted = server as? CastHLSServer {
            let files = CastSubtitleDelivery(subtitles, style: subtitleStyle, startMs: positionMs)
            guard let url = converted.replaceSubtitleFiles(files) else { return }
            loadId += 1
            beginLoading(at: positionMs)
            open(url, CastReceiverSource.playlistType, media.title, true, renderer, loadId)
            return
        }
        guard let host = renderer.controlURL.host,
              let address = CastMediaServer.wifiAddress(),
              let replacement = CastMediaServer(
                  source: media.source,
                  subtitles: subtitles,
                  subtitleStyle: subtitleStyle,
                  startMs: positionMs,
                  access: .receiver(host),
                  localAddress: address
              ) else { return }
        loadId += 1
        let current = loadId
        beginLoading(at: positionMs)
        server?.stop(keepsSubtitles: true)
        server = replacement
        replacement.start { [weak self] url in
            self?.queue.async {
                guard let self, self.loadId == current else { return }
                guard let url else {
                    self.fail(.playback)
                    return
                }
                self.open(url, media.source.contentType, media.title, true, renderer, current)
            }
        }
    }

    private func prepareUrl(
        _ url: String,
        _ contentType: String,
        _ headersJson: String,
        _ title: String,
        _ audio: CastAudioChoice,
        _ subtitles: CastSubtitles?,
        _ renderer: DlnaRenderer,
        _ current: Int,
        completion: @escaping ((url: String, contentType: String)?) -> Void
    ) {
        if contentType == "application/x-mpegURL" || contentType == "application/dash+xml" {
            let proxy = CastHttpProxy()
            let address = renderer.controlURL.host.flatMap {
                proxy.address(for: url, headersJson: headersJson, access: .receiver($0))
            }
            self.proxy = proxy
            completion((address ?? url, contentType))
            return
        }
        guard let target = URL(string: url), let host = renderer.controlURL.host,
              let address = CastMediaServer.wifiAddress() else {
            completion(nil)
            return
        }
        let headers = AirPlayMediaSupport.headers(headersJson)
        CastMediaSource.probe(url: target, headers: headers, fallbackType: contentType, session: session) { [weak self] source in
            guard let self, let source else {
                completion(nil)
                return
            }
            self.queue.async {
                guard self.loadId == current else { return }
                self.needsRestyle = false
                self.media = DlnaMedia(source: source, title: title, subtitles: subtitles)
                self.keepAlive.start()
                self.convert(url, headers, audio, current) { remuxer in
                    if let remuxer, let server = CastHLSServer(
                        remuxer: remuxer,
                        subtitleFiles: subtitles.map {
                            CastSubtitleDelivery($0, style: self.subtitleStyle, startMs: self.positionMs)
                        },
                        access: .receiver(host),
                        localAddress: address
                    ) {
                        CastDiary.note("NuvioCastDlna: converting the audio")
                        self.server = server
                        server.start { url in completion(url.map { ($0, CastReceiverSource.playlistType) }) }
                        return
                    }
                    guard let server = CastMediaServer(
                        source: source,
                        subtitles: subtitles,
                        subtitleStyle: self.subtitleStyle,
                        startMs: self.positionMs,
                        access: .receiver(host),
                        localAddress: address
                    ) else {
                        completion(nil)
                        return
                    }
                    self.server = server
                    server.start { url in completion(url.map { ($0, source.contentType) }) }
                }
            }
        }
    }

    private func convert(
        _ url: String,
        _ headers: [String: String],
        _ audio: CastAudioChoice,
        _ current: Int,
        completion: @escaping (CastRemuxer?) -> Void
    ) {
        guard !rejectsPlaylists else {
            completion(nil)
            return
        }
        conversion.async { [weak self] in
            let remuxer = CastReceiverSource.open(
                url: url,
                headers: headers,
                audio: audio,
                support: .television,
                always: false,
                onCreate: { cancel in
                    self?.queue.async {
                        guard let self, self.loadId == current else {
                            cancel()
                            return
                        }
                        self.cancelConversion = cancel
                    }
                }
            ).remuxer
            self?.queue.async {
                guard let self, self.loadId == current else { return }
                self.cancelConversion = nil
                completion(remuxer)
            }
        }
    }

    private func stopServer() {
        cancelConversion?()
        cancelConversion = nil
        server?.stop()
        server = nil
    }

    private func open(
        _ url: String,
        _ contentType: String,
        _ title: String,
        _ hasSubtitles: Bool,
        _ renderer: DlnaRenderer,
        _ current: Int
    ) {
        let didl = buildDidl(
            url: url,
            title: title,
            contentType: contentType,
            hasSubtitles: hasSubtitles
        )
        let inner = "<InstanceID>0</InstanceID>" +
            "<CurrentURI>\(xmlEscape(url))</CurrentURI>" +
            "<CurrentURIMetaData>\(xmlEscape(didl))</CurrentURIMetaData>"
        request(renderer, "SetAVTransportURI", inner, 20, current) { [weak self] in
            guard let self else { return }
            self.request(renderer, "Play", "<InstanceID>0</InstanceID><Speed>1</Speed>", 90, current) {}
            self.startPolling(renderer)
        }
    }

    private func request(
        _ renderer: DlnaRenderer,
        _ action: String,
        _ inner: String,
        _ timeout: TimeInterval,
        _ current: Int,
        retries: Int = 5,
        onAccepted: @escaping () -> Void
    ) {
        soap(renderer.controlURL, action, inner, timeout: timeout) { [weak self] response in
            self?.queue.async {
                guard let self, self.loadId == current else { return }
                let errorCode = response.flatMap { self.extractTag($0, "errorCode") }
                if response != nil, errorCode == nil {
                    onAccepted()
                    return
                }
                CastDiary.note("NuvioCastDlna: %@ rejected (%@)", action, errorCode ?? "no response")
                if errorCode == Self.busyError, retries > 0 {
                    if action == "SetAVTransportURI" {
                        self.soap(renderer.controlURL, "Stop", "<InstanceID>0</InstanceID>") { _ in }
                    }
                    self.queue.asyncAfter(deadline: .now() + 2) {
                        guard self.loadId == current else { return }
                        self.request(renderer, action, inner, timeout, current, retries: retries - 1, onAccepted: onAccepted)
                    }
                    return
                }
                if action == "Play", response == nil, self.hasPlayed { return }
                if response == nil {
                    if !self.waitForReceiver(isSilent: true) { self.fail(.connection) }
                } else {
                    self.reject()
                }
            }
        }
    }

    private func performPendingSeek(_ renderer: DlnaRenderer) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let request = pendingSeek, hasPlayed, !buffering, !isSeeking, request.isDue(at: now) else { return }
        guard !request.isHopeless(at: now) else {
            CastDiary.note("NuvioCastDlna: Seek given up")
            pendingSeek = nil
            return
        }
        let inner = "<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>\(formatTime(request.positionMs))</Target>"
        let current = loadId
        isSeeking = true
        pendingSeek?.attempted(at: now)
        soap(renderer.controlURL, "Seek", inner, timeout: 12) { [weak self] response in
            self?.queue.async {
                guard let self, self.loadId == current else { return }
                self.isSeeking = false
                guard self.pendingSeek?.positionMs == request.positionMs else {
                    self.performPendingSeek(renderer)
                    return
                }
                let isAccepted = response.map { self.extractTag($0, "errorCode") == nil } ?? false
                self.pendingSeek?.answered(accepted: isAccepted, at: ProcessInfo.processInfo.systemUptime)
                if !isAccepted { CastDiary.note("NuvioCastDlna: Seek not accepted") }
            }
        }
    }

    private func reportMissingSubtitles(_ current: Int) {
        queue.async { [weak self] in
            guard let self, self.casting, self.loadId == current else { return }
            DispatchQueue.main.async { self.listenerRef?.onCastFailure(code: CastFailureCode.subtitles.rawValue) }
        }
    }

    private func resumeSource() -> Bool {
        guard casting, let reload, let positionMs = recovery.resumePosition() else { return false }
        CastDiary.note("NuvioCastDlna: receiver lost the video, sending it again")
        isResuming = true
        beginLoading(at: positionMs)
        let isUnstable = recovery.isUnstable
        DispatchQueue.main.async { [weak self] in
            reload(positionMs)
            guard isUnstable else { return }
            CastDiary.note("NuvioCastDlna: this video keeps restarting")
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
        }
        return true
    }

    private func waitForReceiver(isSilent: Bool = false) -> Bool {
        guard casting, !hasPlayed, let reload, recovery.canKeepWaiting(),
              isSilent || server?.isUnreachable == true else { return false }
        CastDiary.note("NuvioCastDlna: receiver cannot reach this device, waiting")
        recovery.waitForReceiver()
        lookForReceiver()
        loadId += 1
        let waiting = loadId
        stopServer()
        beginLoading(at: positionMs)
        queue.asyncAfter(deadline: .now() + CastRecovery.retryInterval) { [weak self] in
            guard let self, self.casting, self.loadId == waiting else { return }
            self.isResuming = true
            let positionMs = self.positionMs
            DispatchQueue.main.async { reload(positionMs) }
        }
        return true
    }

    private func reject() {
        guard let connected, casting, !waitForReceiver(), !retryWithoutConversion() else { return }
        loadId += 1
        let rejected = loadId
        stopPolling()
        soap(connected.controlURL, "Stop", "<InstanceID>0</InstanceID>") { _ in }
        stopServer()
        media = nil
        playing = false
        buffering = true
        notifyChanged()
        queue.asyncAfter(deadline: .now() + Self.replacementTimeout) { [weak self] in
            guard let self, self.loadId == rejected, self.connected != nil else { return }
            self.endSession()
        }
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceRejected.rawValue)
        }
    }

    private func retryWithoutConversion() -> Bool {
        guard server is CastHLSServer, !hasPlayed, let reload else { return false }
        CastDiary.note("NuvioCastDlna: receiver rejects playlists, sending the original")
        rejectsPlaylists = true
        isResuming = true
        let positionMs = positionMs
        loadId += 1
        stopServer()
        beginLoading(at: positionMs)
        DispatchQueue.main.async { reload(positionMs) }
        return true
    }

    private func reportSlowness() {
        guard !hasReportedSlowness, server?.isUnreachable != true else { return }
        hasReportedSlowness = true
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
        }
    }

    private func fail(_ failure: CastFailureCode) {
        endSession()
        DispatchQueue.main.async { [weak self] in self?.listenerRef?.onCastFailure(code: failure.rawValue) }
    }

    private func endSession() {
        loadId += 1
        if let connected, casting {
            soap(connected.controlURL, "Stop", "<InstanceID>0</InstanceID>") { _ in }
        }
        stopServer()
        rejectsPlaylists = false
        proxy?.stop()
        proxy = nil
        media = nil
        needsRestyle = false
        keepAlive.stop()
        connected = nil
        casting = false
        reload = nil
        isResuming = false
        recovery = CastRecovery()
        playing = false
        buffering = false
        stopPolling()
        notifyChanged()
    }

    func play() {
        queue.async { [weak self] in
            guard let self, let renderer = self.connected else { return }
            self.buffering = true
            self.soap(renderer.controlURL, "Play", "<InstanceID>0</InstanceID><Speed>1</Speed>") { _ in }
        }
    }

    func pause() {
        queue.async { [weak self] in
            guard let self, let renderer = self.connected else { return }
            self.soap(renderer.controlURL, "Pause", "<InstanceID>0</InstanceID>") { _ in }
        }
    }

    func seekTo(positionMs: Int64) {
        queue.async { [weak self] in
            guard let self, let renderer = self.connected else { return }
            self.stall.reset()
            self.positionMs = positionMs
            self.recovery.moved(to: positionMs)
            self.pendingSeek = DlnaSeek(positionMs: positionMs)
            self.performPendingSeek(renderer)
            self.notifyChanged()
        }
    }

    func isCasting() -> Bool { queue.sync { casting } }
    func getPositionMs() -> Int64 { queue.sync { positionMs } }
    func getDurationMs() -> Int64 { queue.sync { durationMs } }
    func getIsPlaying() -> Bool { queue.sync { playing } }
    func getReceiverBitsPerSecond() -> Int64 {
        queue.sync { server as? CastHLSServer }?.receiverBitsPerSecond ?? 0
    }
    func getIsBuffering() -> Bool { queue.sync { buffering || (casting && !hasPlayed && !isPaused) } }

    func destroy() {
        queue.async { [weak self] in
            self?.stopSsdp()
            self?.endSession()
        }
        listenerRef = nil
    }

    private func startPolling(_ renderer: DlnaRenderer) {
        let openedAt = ProcessInfo.processInfo.systemUptime
        stopPolling()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let current = loadId
        var ticks = 0
        var lastTick = CastRecovery.now
        timer.schedule(deadline: .now(), repeating: 0.25)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let tick = CastRecovery.now
            if tick - lastTick > 4 { self.answeredAt = ProcessInfo.processInfo.systemUptime }
            lastTick = tick
            let isSecond = ticks.isMultiple(of: 4)
            ticks += 1
            guard isSecond || !self.hasPlayed || self.pendingSeek != nil else { return }
            self.soap(renderer.controlURL, "GetPositionInfo", "<InstanceID>0</InstanceID>") { [weak self] info in
                guard let self else { return }
                self.queue.async {
                    guard self.casting, self.loadId == current, self.hasPlayed, let info else { return }
                    let reported = self.extractTag(info, "RelTime")
                    let position = self.parseTime(reported)
                    self.clock.observe(position, at: ProcessInfo.processInfo.systemUptime)
                    if !self.isSeeking, self.pendingSeek?.hasLanded(at: reported?.contains(":") == true ? position : nil) == true {
                        self.pendingSeek = nil
                    }
                    if position > 0, self.pendingSeek == nil { self.positionMs = position }
                    let duration = self.parseTime(self.extractTag(info, "TrackDuration"))
                    if duration > 0 { self.durationMs = duration }
                }
            }
            self.soap(renderer.controlURL, "GetTransportInfo", "<InstanceID>0</InstanceID>") { [weak self] transport in
                guard let self else { return }
                self.queue.async {
                    let state = self.extractTag(transport ?? "", "CurrentTransportState") ?? ""
                    guard self.casting, self.loadId == current else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    guard !state.isEmpty else {
                        self.receiverIsQuiet(for: now - self.answeredAt)
                        return
                    }
                    self.answeredAt = now
                    self.isPaused = state == "PAUSED_PLAYBACK"
                    if self.isPaused { self.loadingSince = now }
                    let hasError = self.extractTag(transport ?? "", "CurrentTransportStatus") == "ERROR_OCCURRED"
                    let isIdle = state == "STOPPED" || state == "NO_MEDIA_PRESENT"
                    let isCutOff = isIdle && self.recovery.canKeepWaiting() && self.server?.isUnreachable == true
                    let startLimit = isCutOff ? Self.retryTimeout : Self.startTimeout
                    let isRejected = hasError && now - openedAt > Self.staleErrorTime
                    if !self.hasPlayed, state != "PLAYING", isRejected || now - self.loadingSince > startLimit {
                        CastDiary.note("NuvioCastDlna: did not start (%@)", state)
                        self.reject()
                        return
                    }
                    let isTransitioning = state.hasSuffix("TRANSITIONING")
                    let isMoving = isTransitioning && self.clock.isMoving(at: now)
                    let stillTime = state == "PLAYING" && self.pendingSeek == nil ? self.clock.stillTime(at: now) : 0
                    let isFrozen = stillTime > Self.frozenTime
                    self.playing = (state == "PLAYING" && !isFrozen) || isMoving
                    self.buffering = (isTransitioning && !isMoving) || isFrozen
                    if stillTime > (self.server?.isUnreachable == true ? Self.lostTime : Self.longestStillTime),
                       self.durationMs - self.positionMs > 60_000, self.resumeSource() {
                        return
                    }
                    if self.buffering || (hasError && self.hasPlayed) { self.starvedAt = now }
                    if self.playing, !self.hasPlayed { CastDiary.note("NuvioCastDlna: playing") }
                    self.hasPlayed = self.hasPlayed || self.playing
                    if self.pendingSeek == nil {
                        self.recovery.observe(positionMs: self.positionMs, isPlaying: self.playing)
                        if state == "PAUSED_PLAYBACK" { self.recovery.paused() }
                    }
                    if isSecond {
                        if self.playing { self.playedMs += 1000 }
                        if self.hasPlayed, self.stall.advance(isBuffering: self.buffering, now: now) { self.reportSlowness() }
                    }
                    self.performPendingSeek(renderer)
                    self.restyleSubtitles(renderer)
                    if isSecond { self.followAddress() }
                    guard self.loadId == current else { return }
                    let isStopped = self.hasPlayed && (state == "STOPPED" || state == "NO_MEDIA_PRESENT")
                    self.stoppedPolls = isStopped ? self.stoppedPolls + (isSecond ? 1 : 0) : 0
                    if self.stoppedPolls >= 3 {
                        CastDiary.note("NuvioCastDlna: stopped (%@, error %d, unreachable %d)", state, hasError ? 1 : 0, self.server?.isUnreachable == true ? 1 : 0)
                        let isStarved = self.starvedAt.map { now - $0 < Self.starvedTime } ?? false
                        if isStarved || self.recovery.wasInterrupted(), self.durationMs - self.positionMs > 60_000, self.resumeSource() {
                            return
                        }
                        if self.playedMs < Self.earlyStopMs, self.durationMs - self.positionMs > 60_000 {
                            self.reject()
                        } else {
                            self.endSession()
                        }
                        return
                    }
                    self.notifyChanged()
                }
            }
        }
        pollTimer = timer
        timer.resume()
    }

    private func lookForReceiver() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lookedUpAt > Self.lookupInterval else { return }
        lookedUpAt = now
        sendMSearch()
        for host in CastLocalNetwork.wifi()?.neighbours ?? [] {
            searcher.search(target: mediaRenderer, host: host, port: ssdpPort)
        }
        AirPlayReceiverBrowser.shared.dlnaHosts.forEach(probe)
    }

    private func followAddress() {
        guard server?.hasMoved == true, hasPlayed, playing || buffering, pendingSeek == nil, let reload else { return }
        CastDiary.note("NuvioCastDlna: this device changed address, sending the video again")
        let positionMs = positionMs
        isResuming = true
        beginLoading(at: positionMs)
        DispatchQueue.main.async { reload(positionMs) }
    }

    private func receiverIsQuiet(for time: TimeInterval) {
        if time > Self.movedTime { lookForReceiver() }
        if !hasPlayed, time > Self.quietTime, waitForReceiver(isSilent: true) { return }
        if hasPlayed, time > Self.quietTime, !isPaused {
            recovery.waitForReceiver()
            if !buffering {
                CastDiary.note("NuvioCastDlna: receiver stopped answering")
                playing = false
                buffering = true
                notifyChanged()
            }
        }
        guard time > (hasPlayed ? CastRecovery.longestOutage : Self.silenceLimit),
              !CastPulse.shared.wasContacted(within: Self.quietTime) else { return }
        CastDiary.note("NuvioCastDlna: gave up on the receiver")
        fail(.connection)
    }

    private func stopPolling() {
        pollTimer?.cancel()
        pollTimer = nil
    }

    private func soap(_ controlURL: URL, _ action: String, _ inner: String, timeout: TimeInterval = 5, completion: @escaping (String?) -> Void) {
        var request = URLRequest(url: controlURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(avTransport)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" +
            "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" " +
            "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">" +
            "<s:Body><u:\(action) xmlns:u=\"\(avTransport)\">\(inner)</u:\(action)></s:Body></s:Envelope>"
        request.httpBody = body.data(using: .utf8)
        session.dataTask(with: request) { data, _, _ in
            completion(data.flatMap { String(data: $0, encoding: .utf8) })
        }.resume()
    }

    private func headerValue(_ response: String, _ name: String) -> String? {
        for line in response.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func extractTag(_ xml: String, _ tag: String) -> String? {
        let pattern = "<(?:\\w+:)?\(tag)\\b[^>]*>(.*?)</(?:\\w+:)?\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        guard let match = regex.firstMatch(in: xml, options: [], range: range),
              let group = Range(match.range(at: 1), in: xml) else { return nil }
        return unescapeXml(String(xml[group]))
    }

    private func buildDidl(url: String, title: String, contentType: String, hasSubtitles: Bool) -> String {
        let subtitles = hasSubtitles ? subtitleResources(forVideo: url) : ""
        return "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" " +
            "xmlns:dc=\"http://purl.org/dc/elements/1.1/\" " +
            "xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" " +
            "xmlns:sec=\"http://www.sec.co.kr/\">" +
            "<item id=\"0\" parentID=\"-1\" restricted=\"1\">" +
            "<dc:title>\(xmlEscape(title))</dc:title>" +
            "<upnp:class>object.item.videoItem</upnp:class>" +
            "<res protocolInfo=\"http-get:*:\(contentType):\(CastMediaServer.dlnaFeatures)\">\(xmlEscape(url))</res>" +
            subtitles +
            "</item></DIDL-Lite>"
    }

    private func subtitleResources(forVideo url: String) -> String {
        let formats = subtitleStyle == .standard ? ["srt"] : ["ass", "srt"]
        let resources = formats.map { format in
            let address = xmlEscape(CastMediaServer.subtitlesAddress(forVideo: url, format: format))
            return "<res protocolInfo=\"http-get:*:text/\(format):*\">\(address)</res>"
        }.joined()
        let plain = xmlEscape(CastMediaServer.subtitlesAddress(forVideo: url))
        return resources + "<sec:CaptionInfoEx sec:type=\"srt\">\(plain)</sec:CaptionInfoEx>"
    }

    private func xmlEscape(_ value: String) -> String {
        return value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private func unescapeXml(_ value: String) -> String {
        return value
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private func formatTime(_ ms: Int64) -> String {
        let totalSeconds = max(ms / 1000, 0)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }

    private func parseTime(_ value: String?) -> Int64 {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return 0 }
        let parts = value.split(separator: ":")
        guard parts.count == 3,
              let h = Int64(parts[0]),
              let m = Int64(parts[1]),
              let s = Int64(parts[2].split(separator: ".").first ?? "") else { return 0 }
        return ((h * 3600) + (m * 60) + s) * 1000
    }
}
