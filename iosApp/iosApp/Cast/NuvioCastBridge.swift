import Foundation
import GoogleCast
import ComposeApp

enum NuvioCastRegistration {
    private static var didInitContext = false

    static func register() {
        initializeCastContextIfNeeded()
        NuvioCastBridgeFactory.shared.registerFactory(creator: NuvioCastBridgeCreatorImpl())
    }

    static func initializeCastContextIfNeeded() {
        guard !didInitContext else { return }
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        options.suspendSessionsWhenBackgrounded = false
        GCKCastContext.setSharedInstanceWith(options)
        didInitContext = true
        CastDiary.note("CastPulse: app started")
    }
}

final class NuvioCastBridgeCreatorImpl: NSObject, NuvioCastBridgeCreator {
    func createBridge() -> any NuvioCastBridge {
        return CastNowPlayingBridge(wrapping: NuvioCastBridgeImpl())
    }
}


private struct CastLoad: Equatable {
    let url: String
    let contentType: String
    let headersJson: String
    let audioTrackIndex: Int32
    let audioLanguage: String
}

private struct CastReturn {
    let device: GCKDevice
    let startedAt = CastRecovery.now
    let timer: Timer
    var deadline: TimeInterval
    var steppedAt = CastRecovery.now
    var attempts = 0
    var statusChecks = 0
    var isConnected = false
    var next: (() -> Void)?
}

final class NuvioCastBridgeImpl: NSObject, NuvioCastBridge {
    private static let samePositionMs: Int64 = 10_000
    private static let replacementTimeout: TimeInterval = 40
    private static let suspensionLimit: TimeInterval = 20
    private static let returnInterval: TimeInterval = 1.5
    private static let connectionLimit: TimeInterval = 20
    private static let longestStep: TimeInterval = 10
    private static let contactLimit: TimeInterval = 60
    private static let statusChecks = 3
    private static let attemptsPerNote = 10
    private static let connectionErrors: Set<GCKErrorCode> = [
        .networkError, .timeout, .channelNotConnected, .deviceNotConnected, .networkNotReachable,
        .disconnected, .appDidEnterBackground, .sendBufferFull, .deviceAuthenticationTimeoutFailure,
    ]

    private weak var listenerRef: CastBridgeListener?
    private var remoteClient: GCKRemoteMediaClient?
    private let keepAlive = CastKeepAlive()
    private let source = CastReceiverSource()
    private var start: CastStart?
    private var startTimer: Timer?
    private var lastPositionMs: Int64 = 0
    private var openWithoutSubtitles: ((Int64) -> Void)?
    private var subtitleStyle = CastSubtitleStyle.standard
    private var load: CastLoad?
    private var listsSubtitles = false
    private var wantsSubtitles = false
    private var hasRequestedSubtitles = false
    private var showsSubtitles = false
    private var subtitleSlot = 0
    private var openAgain: ((Int64, Bool) -> Void)?
    private var loadRequestID: GCKRequestID?
    private var seekRequestID: GCKRequestID?
    private var stall = CastStall()
    private var recovery = CastRecovery()
    private var reload: ((Int64) -> Void)?
    private var hasReportedSlowness = false
    private var slownessReportedAt: TimeInterval?
    private var emptiedAt: TimeInterval?
    private static let emptyingInterval: TimeInterval = 600
    private static let replacementTime: TimeInterval = 40
    private var refreshTimer: Timer?
    private var nextDevice: GCKDevice?
    private var returning: CastReturn?
    private var openedURL: URL?
    private var shownURL: URL?
    private var hasOwnSession = false
    private var suspensionTimer: Timer?
    private var connectionTimer: Timer?
    private let gate = CastSessionGate { stopCasting in
        let manager = GCKCastContext.sharedInstance().sessionManager
        if stopCasting {
            manager.endSessionAndStopCasting(true)
        } else {
            manager.endSession()
        }
    }
    private var loadCount = 0

    private var castContext: GCKCastContext { GCKCastContext.sharedInstance() }
    private var sessionManager: GCKSessionManager { castContext.sessionManager }
    private var discoveryManager: GCKDiscoveryManager { castContext.discoveryManager }

    override init() {
        super.init()
        NuvioCastRegistration.initializeCastContextIfNeeded()
        sessionManager.add(self)
        discoveryManager.add(self)
        discoveryManager.passiveScan = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(castStateChanged),
            name: NSNotification.Name.gckCastStateDidChange,
            object: nil,
        )
        if let client = sessionManager.currentCastSession?.remoteMediaClient {
            bindRemoteClient(client)
        }
    }

    func setListener(listener: CastBridgeListener?) {
        self.listenerRef = listener
    }

    @objc private func castStateChanged() { notifyChanged() }

    private func notifyChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastStateChanged()
        }
    }


    func startDiscovery() {
        discoveryManager.passiveScan = false
        discoveryManager.startDiscovery()
    }

    func stopDiscovery() {
        // Keep passive discovery alive so the cast button keeps reflecting availability.
        discoveryManager.passiveScan = true
    }

    func watchReceivers(enabled: Bool) {
        guard enabled else { return }
        discoveryManager.startDiscovery()
    }

    func getDeviceCount() -> Int32 { Int32(discoveryManager.deviceCount) }
    func getDeviceId(at: Int32) -> String { device(at)?.deviceID ?? "" }
    func getDeviceName(at: Int32) -> String { device(at)?.friendlyName ?? "" }
    func getDeviceModel(at: Int32) -> String { device(at) != nil ? "Google Cast" : "" }

    func getDeviceAddress(at: Int32) -> String { device(at)?.networkAddress.ipAddress ?? "" }

    private func device(_ index: Int32) -> GCKDevice? {
        guard index >= 0, UInt(index) < discoveryManager.deviceCount else { return nil }
        return discoveryManager.device(at: UInt(index))
    }

    func connect(deviceId: String) {
        abandonReturn()
        let candidate = (0..<discoveryManager.deviceCount).map { discoveryManager.device(at: $0) }
            .first { $0.deviceID == deviceId }
        guard let candidate else {
            listenerRef?.onCastFailure(code: CastFailureCode.connection.rawValue)
            return
        }
        guard let session = sessionManager.currentSession else {
            begin(candidate)
            return
        }
        guard gate.isSuspended else {
            nextDevice = candidate
            gate.end(stopCasting: true)
            return
        }
        if session.device.deviceID == deviceId {
            nextDevice = nil
            gate.keep()
        } else {
            nextDevice = candidate
            gate.end(stopCasting: true)
        }
        waitForConnection()
        notifyChanged()
    }

    private func begin(_ device: GCKDevice) {
        guard !gate.start({ sessionManager.startSession(with: device) }) else { return }
        listenerRef?.onCastFailure(code: CastFailureCode.connection.rawValue)
    }

    private func waitForConnection() {
        connectionTimer?.invalidate()
        connectionTimer = Timer.scheduledTimer(withTimeInterval: Self.connectionLimit, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.connectionTimer = nil
            self.nextDevice = nil
            self.gate.end(stopCasting: true)
            self.notifyChanged()
            self.listenerRef?.onCastFailure(code: CastFailureCode.connection.rawValue)
        }
    }

    private func finishConnecting() {
        connectionTimer?.invalidate()
        connectionTimer = nil
    }

    func disconnect() {
        nextDevice = nil
        finishConnecting()
        abandonReturn()
        gate.end(stopCasting: true)
        guard gate.isSuspended else { return }
        unbindRemoteClient()
        notifyChanged()
    }

    func getConnectionState() -> Int32 {
        if connectionTimer != nil { return 2 }
        if gate.isClosing { return discoveryManager.deviceCount > 0 ? 1 : 0 }
        if returning != nil || suspensionTimer != nil { return 3 }
        switch castContext.castState {
        case .noDevicesAvailable: return 0
        case .notConnected: return 1
        case .connecting: return 2
        case .connected: return 3
        @unknown default: return 1
        }
    }

    func getConnectedDeviceId() -> String {
        connectedDevice?.deviceID ?? ""
    }

    func getConnectedDeviceName() -> String {
        connectedDevice?.friendlyName ?? ""
    }

    func getConnectedDeviceAddress() -> String {
        connectedDevice?.networkAddress.ipAddress ?? ""
    }

    private var connectedDevice: GCKDevice? {
        guard !gate.isClosing else { return nil }
        return returning?.device ?? sessionManager.currentCastSession?.device
    }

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
        if returning != nil {
            returning?.next = { reload(startPositionMs) }
            return
        }
        guard let session = sessionManager.currentCastSession, let client = session.remoteMediaClient else { return }
        self.reload = reload
        let choice = CastSubtitleChoice(
            url: subtitleUrl,
            trackIndex: subtitleTrackIndex,
            language: subtitleLanguage,
            delayMs: subtitleDelayMs
        )
        let makeSubtitles = { [weak self] in
            choice.map {
                CastSubtitles(
                    $0,
                    videoURL: url,
                    headers: AirPlayMediaSupport.headers(headersJson),
                    startMs: startPositionMs,
                    onUnavailable: { self?.reportMissingSubtitles() }
                )
            }
        }
        let load = CastLoad(
            url: url,
            contentType: contentType,
            headersJson: headersJson,
            audioTrackIndex: audioTrackIndex,
            audioLanguage: audioLanguage
        )
        if load != self.load {
            recovery.startAgain()
            emptiedAt = nil
        }
        if load == self.load, abs(startPositionMs - getPositionMs()) < Self.samePositionMs,
           changeSubtitles(client, makeSubtitles) {
            return
        }
        self.load = load
        loadCount += 1
        stall.reset()
        hasReportedSlowness = false
        slownessReportedAt = nil
        let metadata = GCKMediaMetadata(metadataType: .movie)
        metadata.setString(title, forKey: kGCKMetadataKeyTitle)
        if !subtitle.isEmpty { metadata.setString(subtitle, forKey: kGCKMetadataKeySubtitle) }
        if !posterUrl.isEmpty, let posterURL = URL(string: posterUrl) {
            metadata.addImage(GCKImage(url: posterURL, width: 480, height: 720))
        }

        bindRemoteClient(client)
        listsSubtitles = false
        wantsSubtitles = choice != nil
        showsSubtitles = wantsSubtitles
        subtitleSlot = 0
        openAgain = nil
        hasRequestedSubtitles = false
        openWithoutSubtitles = nil
        loadRequestID = nil
        seekRequestID = nil
        start = CastStart(positionMs: startPositionMs, contentType: contentType)
        keepAlive.start()
        watchStart()
        notifyChanged()
        let subtitles = makeSubtitles()
        source.prepare(
            url: url,
            contentType: contentType,
            headersJson: headersJson,
            audio: CastAudioChoice(index: Int(audioTrackIndex), language: audioLanguage),
            subtitles: subtitles,
            listsSubtitles: true,
            startMs: startPositionMs,
            access: session.device.networkAddress.ipAddress.map(CastServerAccess.receiver)
        ) { [weak self] media in
            guard let self, let position = self.start?.positionMs else { return }
            guard let media else {
                self.rejectSource()
                return
            }
            if subtitles != nil, !media.isConverted { self.reportMissingSubtitles() }
            self.listsSubtitles = media.isConverted
            self.open(media, metadata: metadata, positionMs: position, client: client)
            guard media.isConverted else { return }
            self.openAgain = { [weak self, weak client] position, isExact in
                guard let self, let client else { return }
                self.wantsSubtitles = self.showsSubtitles
                self.hasRequestedSubtitles = false
                self.open(media, metadata: metadata, positionMs: position, isExact: isExact, client: client)
            }
            self.openWithoutSubtitles = { [weak self, weak client] position in
                guard let self, let client else { return }
                self.source.hideSubtitles()
                self.listsSubtitles = false
                if subtitles != nil { self.reportMissingSubtitles() }
                self.open(media, metadata: metadata, positionMs: position, client: client)
            }
        }
    }

    private func open(
        _ media: CastReceiverMedia,
        metadata: GCKMediaMetadata,
        positionMs: Int64,
        isExact: Bool = false,
        client: GCKRemoteMediaClient
    ) {
        let infoBuilder = GCKMediaInformationBuilder(contentURL: media.url)
        infoBuilder.streamType = .buffered
        infoBuilder.contentType = media.contentType
        infoBuilder.metadata = metadata
        if media.isConverted {
            infoBuilder.hlsSegmentFormat = .FMP4
            infoBuilder.hlsVideoSegmentFormat = .FMP4
        }
        if listsSubtitles { infoBuilder.textTrackStyle = trackStyle }

        let start = CastStart(
            positionMs: media.isConverted && !isExact ? source.startMs(near: positionMs) : positionMs,
            contentType: media.contentType
        )
        let requestBuilder = GCKMediaLoadRequestDataBuilder()
        requestBuilder.mediaInformation = infoBuilder.build()
        requestBuilder.autoplay = true
        requestBuilder.startTime = TimeInterval(start.loadPositionMs) / 1000.0
        self.start = start
        openedURL = media.url
        shownURL = nil
        let request = client.loadMedia(with: requestBuilder.build())
        request.delegate = self
        loadRequestID = request.requestID
        watchStart()
    }

    private func changeSubtitles(_ client: GCKRemoteMediaClient, _ make: () -> CastSubtitles?) -> Bool {
        let tracks = textTracks(client)
        guard listsSubtitles, start?.isPending == false, !tracks.isEmpty else { return false }
        wantsSubtitles = false
        if let subtitles = make() {
            guard let slot = source.replaceSubtitles(subtitles), tracks.indices.contains(slot) else {
                subtitles.cancel()
                return false
            }
            showsSubtitles = true
            subtitleSlot = slot
            client.setActiveTrackIDs([tracks[slot]])
            client.setTextTrackStyle(trackStyle)
        } else {
            showsSubtitles = false
            client.setActiveTrackIDs([])
        }
        notifyChanged()
        return true
    }

    private func showOpeningSubtitles(_ client: GCKRemoteMediaClient) {
        let tracks = textTracks(client)
        guard listsSubtitles, wantsSubtitles, client.mediaStatus?.activeTrackIDs?.isEmpty != false,
              tracks.indices.contains(subtitleSlot) else { return }
        hasRequestedSubtitles = true
        client.setActiveTrackIDs([tracks[subtitleSlot]])
    }

    private func textTracks(_ client: GCKRemoteMediaClient) -> [NSNumber] {
        (client.mediaStatus?.mediaInformation?.mediaTracks ?? [])
            .filter { $0.type == .text }
            .map { NSNumber(value: $0.identifier) }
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
        guard style != subtitleStyle else { return }
        subtitleStyle = style
        guard listsSubtitles else { return }
        sessionManager.currentCastSession?.remoteMediaClient?.setTextTrackStyle(trackStyle)
    }

    private var trackStyle: GCKMediaTextTrackStyle {
        let result = GCKMediaTextTrackStyle.createDefault()
        guard subtitleStyle != .standard else { return result }
        result.fontScale = subtitleStyle.scale
        result.foregroundColor = Self.color(subtitleStyle.text)
        result.backgroundColor = Self.color(subtitleStyle.background)
        result.edgeType = subtitleStyle.outline.isVisible ? .outline : .none
        result.edgeColor = Self.color(subtitleStyle.outline)
        result.fontStyle = subtitleStyle.isBold ? .bold : .normal
        return result
    }

    private static func color(_ value: CastColor) -> GCKColor {
        GCKColor(
            red: CGFloat(value.red) / 255,
            green: CGFloat(value.green) / 255,
            blue: CGFloat(value.blue) / 255,
            alpha: value.alpha
        )
    }

    private func reportMissingSubtitles() {
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.subtitles.rawValue)
        }
    }

    private func watchStart() {
        startTimer?.invalidate()
        startTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.checkStart()
        }
    }

    private func checkStart() {
        guard let client = remoteClient, start != nil else {
            startTimer?.invalidate()
            return
        }
        client.requestStatus()
        let status = client.mediaStatus
        let action = start?.advance(
            isPlaying: status?.playerState == .playing,
            isPaused: status?.playerState == .paused,
            positionMs: Self.toMs(status?.streamPosition ?? 0),
            now: ProcessInfo.processInfo.systemUptime
        )
        switch action {
        case .seek(let positionMs):
            let request = seek(client, to: positionMs)
            request.delegate = self
            seekRequestID = request.requestID
        case .finished:
            CastDiary.note("NuvioCast: playing")
            startTimer?.invalidate()
            stall.reset()
            watchPlayback()
            showOpeningSubtitles(client)
            notifyChanged()
        case .timedOut:
            openWithoutSubtitles = nil
            rejectSource()
        case .wait, .none:
            if source.isTooSlow || (isReceiverFull && status?.playerState == .buffering) { reportSlowness() }
        }
    }

    private func watchPlayback() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.start?.isPending == false else { return }
            let isStalled = self.stall.advance(
                isBuffering: self.getIsBuffering(),
                isSlow: self.source.isTooSlow || self.isReceiverFull,
                now: ProcessInfo.processInfo.systemUptime
            )
            self.recovery.observe(positionMs: self.getPositionMs(), isPlaying: self.getIsPlaying())
            if self.remoteClient?.mediaStatus?.playerState == .paused { self.recovery.paused() }
            if isStalled {
                if self.isReceiverFull, self.emptyReceiver() || self.skipStretch() { return }
                self.reportSlowness()
            }
            if self.getIsPlaying() || self.getIsBuffering() { self.followAddress() }
            self.notifyChanged()
        }
    }

    private func closeSource() {
        openAgain = nil
        source.stop()
    }

    private func emptyReceiver() -> Bool {
        let now = CastRecovery.now
        guard let openAgain, emptiedAt.map({ now - $0 > Self.emptyingInterval }) ?? true else { return false }
        CastDiary.note("NuvioCast: receiver is full and does not move, sending the video again")
        emptiedAt = now
        stall.reset()
        openAgain(getPositionMs(), false)
        return true
    }

    private func skipStretch() -> Bool {
        guard let openAgain, let slownessReportedAt, CastRecovery.now - slownessReportedAt > Self.replacementTime,
              let next = source.nextStartMs(after: getPositionMs()) else { return false }
        CastDiary.note("NuvioCast: receiver cannot hold this stretch, moving to the next one")
        emptiedAt = CastRecovery.now
        stall.reset()
        openAgain(next, true)
        return true
    }

    private func reportSlowness() {
        guard !hasReportedSlowness, isReceiverFull || !source.isUnreachable else { return }
        hasReportedSlowness = true
        slownessReportedAt = CastRecovery.now
        CastDiary.note(
            "NuvioCast: receiver too slow (%lld kbps, full %d)", getReceiverBitsPerSecond() / 1000, isReceiverFull ? 1 : 0
        )
        listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
    }

    private func seek(_ client: GCKRemoteMediaClient, to positionMs: Int64) -> GCKRequest {
        let options = GCKMediaSeekOptions()
        options.interval = TimeInterval(positionMs) / 1000.0
        return client.seek(with: options)
    }

    private func beginReturn(to device: GCKDevice) {
        guard returning == nil else { return }
        suspensionTimer?.invalidate()
        suspensionTimer = nil
        CastDiary.note("NuvioCast: connection lost, returning to the receiver")
        startTimer?.invalidate()
        refreshTimer?.invalidate()
        remoteClient?.remove(self)
        remoteClient = nil
        let timer = Timer.scheduledTimer(withTimeInterval: Self.returnInterval, repeats: true) { [weak self] _ in
            self?.continueReturn()
        }
        discoveryManager.passiveScan = false
        discoveryManager.startDiscovery()
        returning = CastReturn(device: device, timer: timer, deadline: CastRecovery.now + CastRecovery.longestOutage)
        if start?.isPending == true {
            closeSource()
            returning?.next = { [weak self] in self?.retry() }
        }
        notifyChanged()
    }

    private func continueReturn() {
        guard let returning else { return }
        let now = CastRecovery.now
        if now - returning.steppedAt > Self.longestStep {
            self.returning?.deadline = max(returning.deadline, now + Self.connectionLimit)
        }
        self.returning?.steppedAt = now
        guard now < self.returning?.deadline ?? 0 || CastPulse.shared.wasContacted(within: Self.contactLimit) else {
            CastDiary.note("NuvioCast: could not return (%d attempts)", Int32(returning.attempts))
            abandonReturn()
            return
        }
        recovery.waitForReceiver()
        guard !gate.isSuspended else { return }
        guard let session = sessionManager.currentCastSession else {
            let hasStarted = gate.start { sessionManager.startSession(with: known(returning.device)) }
            if returning.attempts == 0, !hasStarted { CastDiary.note("NuvioCast: session refused, trying again") }
            self.returning?.attempts += 1
            return
        }
        guard session.connectionState == .connected, let client = session.remoteMediaClient else { return }
        guard returning.isConnected else {
            self.returning?.isConnected = true
            _ = client.requestStatus()
            return
        }
        if client.mediaStatus == nil, returning.statusChecks < Self.statusChecks {
            self.returning?.statusChecks += 1
            return
        }
        CastDiary.note(
            "NuvioCast: returned after %.0f s (%d attempts)",
            CastRecovery.now - returning.startedAt,
            Int32(returning.attempts)
        )
        finishReturn(client)
    }

    private func finishReturn(_ client: GCKRemoteMediaClient) {
        let next = returning?.next
        returning?.timer.invalidate()
        returning = nil
        discoveryManager.passiveScan = true
        bindRemoteClient(client)
        let status = client.mediaStatus
        let isActive = status.map { $0.playerState != .idle && $0.playerState != .unknown } ?? false
        let isOwn = isActive && status?.mediaInformation?.contentURL.map { $0 == openedURL || $0 == shownURL } == true
        if let next, isOwn || !isActive {
            next()
        } else if isOwn {
            watchPlayback()
        } else if isActive || !resumeSource() {
            gate.end(stopCasting: false)
            unbindRemoteClient()
        }
        notifyChanged()
    }

    private func abandonReturn() {
        guard let returning else { return }
        returning.timer.invalidate()
        self.returning = nil
        discoveryManager.passiveScan = true
        if sessionManager.currentSession != nil { gate.end(stopCasting: false) }
        unbindRemoteClient()
        notifyChanged()
    }

    private func resumeSource() -> Bool {
        guard start?.isPending == false, let reload, let positionMs = recovery.resumePosition() else { return false }
        CastDiary.note("NuvioCast: receiver lost the video, sending it again")
        send(again: reload, at: positionMs)
        if recovery.isUnstable { reportInstability() }
        return true
    }

    private func reportInstability() {
        CastDiary.note("NuvioCast: this video keeps restarting")
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
        }
    }

    private func followAddress() {
        guard source.hasMoved, start?.isPending == false, let reload else { return }
        CastDiary.note("NuvioCast: this device changed address, sending the video again")
        send(again: reload, at: getPositionMs())
    }

    private func send(again reload: (Int64) -> Void, at positionMs: Int64) {
        let kept = recovery
        startTimer?.invalidate()
        refreshTimer?.invalidate()
        start = CastStart(positionMs: positionMs, contentType: "")
        load = nil
        reload(positionMs)
        recovery = kept
    }

    private func known(_ device: GCKDevice) -> GCKDevice {
        (0..<discoveryManager.deviceCount).map { discoveryManager.device(at: $0) }
            .first { $0.deviceID == device.deviceID } ?? device
    }

    private var isReceiverFull: Bool {
        source.isReceiverFull(at: getPositionMs(), isOpening: start?.isPending == true)
    }

    private func waitForReceiver() -> Bool {
        guard let start, start.isPending, recovery.canKeepWaiting(), source.isUnreachable, !isReceiverFull else { return false }
        CastDiary.note("NuvioCast: receiver cannot reach this device, waiting")
        recovery.waitForReceiver()
        closeSource()
        self.start = CastStart(positionMs: start.positionMs, contentType: "")
        openWithoutSubtitles = nil
        loadRequestID = nil
        seekRequestID = nil
        notifyChanged()
        let waiting = loadCount
        DispatchQueue.main.asyncAfter(deadline: .now() + CastRecovery.retryInterval) { [weak self] in
            guard let self, self.loadCount == waiting, self.returning == nil else { return }
            self.retry()
        }
        return true
    }

    private func retry() {
        guard let start, start.isPending, let reload else { return }
        let kept = recovery
        reload(start.positionMs)
        recovery = kept
    }

    private func returnIfDisconnected() -> Bool {
        guard returning == nil, load != nil, !gate.isClosing, !sessionManager.hasConnectedCastSession(),
              let device = sessionManager.currentSession?.device else { return false }
        beginReturn(to: device)
        return true
    }

    private func rejectSource() {
        guard !returnIfDisconnected() else { return }
        startTimer?.invalidate()
        refreshTimer?.invalidate()
        guard !waitForReceiver() else { return }
        if let retry = openWithoutSubtitles, start?.isPending == true {
            openWithoutSubtitles = nil
            retry(start?.positionMs ?? 0)
            return
        }
        closeSource()
        load = nil
        loadRequestID = nil
        seekRequestID = nil
        let positionMs = start?.isPending == true ? start?.positionMs : lastPositionMs
        start = CastStart(positionMs: positionMs ?? 0, contentType: "")
        notifyChanged()
        let rejected = loadCount
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.replacementTimeout) { [weak self] in
            guard let self, self.loadCount == rejected, self.load == nil, self.start != nil else { return }
            self.disconnect()
        }
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceRejected.rawValue)
        }
    }

    func play() { remoteClient?.play() }
    func pause() { remoteClient?.pause() }

    func seekTo(positionMs: Int64) {
        if start?.isPending == true {
            start?.positionMs = positionMs
            notifyChanged()
        } else if let client = remoteClient {
            stall.reset()
            let current = getPositionMs()
            lastPositionMs = positionMs
            recovery.moved(to: positionMs)
            if let openAgain, client.mediaStatus?.playerState != .paused, source.needsReload(from: current, to: positionMs) {
                openAgain(positionMs, positionMs > current && source.startMs(near: positionMs) <= current)
                notifyChanged()
            } else {
                _ = seek(client, to: positionMs)
            }
        }
    }

    func isCasting() -> Bool {
        guard sessionManager.hasConnectedCastSession() || suspensionTimer != nil || returning != nil else { return false }
        return start != nil || remoteClient?.mediaStatus?.mediaInformation != nil
    }

    func getPositionMs() -> Int64 {
        if let start, start.isPending { return start.positionMs }
        guard let client = remoteClient, sessionManager.hasConnectedCastSession(),
              let status = client.mediaStatus, status.playerState != .idle, status.playerState != .unknown,
              !isForeign(status) else { return lastPositionMs }
        lastPositionMs = Self.toMs(client.approximateStreamPosition())
        return lastPositionMs
    }

    private func isForeign(_ status: GCKMediaStatus) -> Bool {
        guard let shownURL, let current = status.mediaInformation?.contentURL else { return false }
        return current != shownURL && current != openedURL
    }

    func getDurationMs() -> Int64 {
        guard start?.isPending != true else { return 0 }
        let duration = remoteClient?.mediaStatus?.mediaInformation?.streamDuration ?? 0
        return Self.toMs(duration)
    }

    private static func toMs(_ seconds: TimeInterval) -> Int64 {
        guard seconds.isFinite else { return 0 }
        return Int64(seconds * 1000)
    }

    func getIsPlaying() -> Bool {
        start?.isPending != true && remoteClient?.mediaStatus?.playerState == .playing
    }

    func getReceiverBitsPerSecond() -> Int64 { source.receiverBitsPerSecond }

    func getIsBuffering() -> Bool {
        if start?.isPending == true || returning != nil { return true }
        let state = remoteClient?.mediaStatus?.playerState
        return state == .buffering || state == .loading
    }

    func destroy() {
        sessionManager.remove(self)
        discoveryManager.remove(self)
        unbindRemoteClient()
        NotificationCenter.default.removeObserver(self)
        listenerRef = nil
    }

    private func bindRemoteClient(_ client: GCKRemoteMediaClient) {
        guard remoteClient !== client else { return }
        remoteClient?.remove(self)
        remoteClient = client
        client.add(self)
    }

    private func unbindRemoteClient() {
        startTimer?.invalidate()
        refreshTimer?.invalidate()
        suspensionTimer?.invalidate()
        suspensionTimer = nil
        loadCount += 1
        closeSource()
        load = nil
        reload = nil
        recovery = CastRecovery()
        keepAlive.stop()
        start = nil
        openWithoutSubtitles = nil
        lastPositionMs = 0
        remoteClient?.remove(self)
        remoteClient = nil
    }
}

extension NuvioCastBridgeImpl: GCKSessionManagerListener {
    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) {
        hasOwnSession = true
        finishConnecting()
        guard returning == nil else { return }
        handleSession(session)
    }

    func sessionManager(
        _ sessionManager: GCKSessionManager,
        didSuspend session: GCKSession,
        with reason: GCKConnectionSuspendReason
    ) {
        gate.suspended()
        CastDiary.note("NuvioCast: session suspended (%ld)", reason.rawValue)
        guard load != nil, suspensionTimer == nil, returning == nil else { return }
        suspensionTimer = Timer.scheduledTimer(withTimeInterval: Self.suspensionLimit, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.suspensionTimer = nil
            guard self.load != nil else { return }
            self.beginReturn(to: session.device)
        }
        notifyChanged()
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        CastDiary.note("NuvioCast: session resumed")
        suspensionTimer?.invalidate()
        suspensionTimer = nil
        guard !gate.resumed() else { return }
        finishConnecting()
        guard hasOwnSession else {
            DispatchQueue.main.async { [weak self] in self?.gate.end(stopCasting: true) }
            return
        }
        guard returning == nil else { return }
        handleSession(session)
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) {
        CastDiary.note("NuvioCast: session ended (%ld)", (error as NSError?)?.code ?? 0)
        gate.ended()
        returning?.isConnected = false
        guard returning == nil else { return }
        if nextDevice == nil, let error = error as NSError?,
           let code = GCKErrorCode(rawValue: error.code), Self.connectionErrors.contains(code), load != nil {
            beginReturn(to: session.device)
            return
        }
        unbindRemoteClient()
        notifyChanged()
        guard let device = nextDevice else { return }
        nextDevice = nil
        DispatchQueue.main.async { [weak self] in self?.begin(device) }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession, withError error: Error) {
        let attempts = returning?.attempts ?? 0
        if attempts <= 1 || attempts % Self.attemptsPerNote == 0 {
            CastDiary.note("NuvioCast: session failed to start (%ld, attempt %d)", (error as NSError).code, Int32(attempts))
        }
        gate.ended()
        guard returning == nil else { return }
        finishConnecting()
        notifyChanged()
        listenerRef?.onCastFailure(code: CastFailureCode.connection.rawValue)
    }

    private func handleSession(_ session: GCKSession) {
        if let castSession = session as? GCKCastSession, let client = castSession.remoteMediaClient {
            bindRemoteClient(client)
        }
        notifyChanged()
    }
}

extension NuvioCastBridgeImpl: GCKDiscoveryManagerListener {
    func didUpdateDeviceList() {
        notifyChanged()
    }
}

extension NuvioCastBridgeImpl: GCKRemoteMediaClientListener {
    func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        if start?.isLoaded == true, let mediaStatus, mediaStatus.playerState == .idle {
            switch mediaStatus.idleReason {
            case .finished:
                gate.end(stopCasting: true)
            case .interrupted, .cancelled:
                gate.end(stopCasting: false)
            case .error:
                CastDiary.note("NuvioCast: receiver error (unreachable %d)", source.isUnreachable ? 1 : 0)
                if !resumeSource() { rejectSource() }
            default:
                break
            }
        } else if start?.isLoaded == true, let mediaStatus, isForeign(mediaStatus) {
            CastDiary.note("NuvioCast: receiver is showing another video")
            gate.end(stopCasting: false)
        } else if mediaStatus == nil, start?.isLoaded == true, recovery.wasInterrupted(),
                  sessionManager.hasConnectedCastSession() {
            if !resumeSource() { gate.end(stopCasting: false) }
        }
        if start?.isLoaded == true, !hasRequestedSubtitles { showOpeningSubtitles(client) }
        notifyChanged()
    }
}

extension NuvioCastBridgeImpl: GCKRequestDelegate {
    func requestDidComplete(_ request: GCKRequest) {
        if request.requestID == loadRequestID {
            start?.isLoaded = true
            shownURL = remoteClient?.mediaStatus?.mediaInformation?.contentURL
        } else if request.requestID == seekRequestID {
            start?.seekFinished(succeeded: true)
        }
        notifyChanged()
    }

    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        if request.requestID == loadRequestID {
            CastDiary.note("NuvioCast: load rejected (%ld)", error.code)
            rejectSource()
        } else if request.requestID == seekRequestID {
            start?.seekFinished(succeeded: false)
        }
    }

    func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) {
        if request.requestID == seekRequestID { start?.seekFinished(succeeded: false) }
    }
}
