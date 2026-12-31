import AVFoundation
import ComposeApp
import Foundation

enum NuvioAirPlayRegistration {
    static func register() {
        NuvioAirPlayBridgeFactory.shared.registerFactory(creator: NuvioAirPlayBridgeCreatorImpl())
    }
}

final class NuvioAirPlayBridgeCreatorImpl: NSObject, NuvioCastBridgeCreator {
    func createBridge() -> any NuvioCastBridge { CastNowPlayingBridge(wrapping: NuvioAirPlayBridgeImpl()) }
}

final class NuvioAirPlayBridgeImpl: NSObject, NuvioCastBridge {
    private enum Phase { case idle, choosing, connected, casting }

    private static let deviceId = "airplay::system"
    private static let routeTimeout: TimeInterval = 20
    private static let readyTimeout: TimeInterval = 45
    private static let replacementTimeout: TimeInterval = 40
    private static let externalTimeout: TimeInterval = 15
    private static let externalLossGrace: TimeInterval = 4
    private static let backgroundLossGrace: TimeInterval = 15
    private static let networkLossGrace: TimeInterval = 120

    private weak var listenerRef: CastBridgeListener?
    private let routePicker = AirPlayRoutePicker()
    private var phase = Phase.idle
    private var routeObserver: NSObjectProtocol?
    private var adoption = AirPlayRouteAdoption()
    private var routeName = ""
    private var isAwaitingRoute = false
    private let audioHold = CastAudioHold()
    private let grace = BackgroundGrace()
    private let source = CastReceiverSource()
    private var player: AVPlayer? {
        didSet {
            audioHold.isHeld = player != nil
            if player == nil { CastPulse.shared.stop(self) } else { CastPulse.shared.start(self) }
        }
    }
    private var observations: [NSKeyValueObservation] = []
    private var itemObservers: [NSObjectProtocol] = []
    private var timeObserver: Any?
    private var startPositionMs: Int64 = 0
    private var hasStarted = false
    private var showsSubtitles = false
    private var subtitleStyle = CastSubtitleStyle.standard
    private var subtitleSlot = 0
    private var hasBeenExternal = false
    private var loss: (at: TimeInterval, wasPlaying: Bool)?
    private var attempt = 0
    private var convert: (() -> Void)?
    private var stall = CastStall()
    private var recovery = CastRecovery()
    private var reload: ((Int64) -> Void)?
    private var hasReportedSlowness = false

    override init() {
        super.init()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.routeChanged() }
    }

    deinit {
        routeObserver.map(NotificationCenter.default.removeObserver)
    }

    func setListener(listener: CastBridgeListener?) { listenerRef = listener }

    func watchReceivers(enabled: Bool) {}
    func startDiscovery() {}
    func stopDiscovery() {}
    func getDeviceCount() -> Int32 { 1 }
    func getDeviceId(at: Int32) -> String { Self.deviceId }
    func getDeviceName(at: Int32) -> String { getConnectedDeviceName().isEmpty ? "AirPlay" : routeName }
    func getDeviceModel(at: Int32) -> String { "AirPlay" }
    func getDeviceAddress(at: Int32) -> String { "" }
    func getConnectedDeviceAddress() -> String { "" }

    func connect(deviceId: String) {
        endSession()
        adoption.reset()
        VideoRouteSession.prepareForReceiver()
        phase = .choosing
        attempt += 1
        let current = attempt
        notifyChanged()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isCurrent(current, .choosing) else { return }
            self.routePicker.present { [weak self] presented in
                guard let self, self.isCurrent(current, .choosing) else { return }
                presented ? self.waitForRoute(current) : self.fail(.connection)
            }
        }
    }

    func disconnect() {
        guard phase != .idle else { return }
        endSession()
        decline(.playback)
        notifyChanged()
    }

    func getConnectionState() -> Int32 {
        switch phase {
        case .idle: return 1
        case .choosing: return 2
        case .connected, .casting: return 3
        }
    }

    func getConnectedDeviceId() -> String {
        phase == .connected || phase == .casting ? Self.deviceId : ""
    }

    func getConnectedDeviceName() -> String {
        phase == .connected || phase == .casting ? routeName : ""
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
        guard phase == .connected || phase == .casting else { return }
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
        self.reload = reload
        recovery.startAgain()
        closePlayer()
        phase = .casting
        attempt += 1
        let current = attempt
        self.startPositionMs = max(0, startPositionMs)
        hasStarted = false
        hasBeenExternal = false
        stall.reset()
        hasReportedSlowness = false
        notifyChanged()
        let choice = CastSubtitleChoice(
            url: subtitleUrl,
            trackIndex: subtitleTrackIndex,
            language: subtitleLanguage,
            delayMs: subtitleDelayMs
        )
        let isPlaylist = contentType == "application/x-mpegURL"
        let mediaURL = AirPlayMediaSupport.playableURL(url, contentType: contentType)
        let subtitles = isPlaylist ? nil : choice.map {
            CastSubtitles(
                $0,
                videoURL: url,
                headers: AirPlayMediaSupport.headers(headersJson),
                startMs: startPositionMs,
                onUnavailable: { [weak self] in self?.reportMissingSubtitles(current) }
            )
        }
        if choice != nil, isPlaylist { reportMissingSubtitles(current) }
        showsSubtitles = subtitles != nil
        subtitleSlot = 0
        let openingStyle = subtitleStyle
        let conversion = { [weak self] in
            guard let self else { return }
            self.convert = nil
            self.source.prepare(
                url: url,
                contentType: contentType,
                headersJson: headersJson,
                audio: CastAudioChoice(index: Int(audioTrackIndex), language: audioLanguage),
                subtitles: subtitles,
                listsSubtitles: subtitles != nil,
                subtitleStyle: openingStyle,
                startMs: startPositionMs,
                announcesStart: true,
                access: CastLocalNetwork.wifi().map(CastServerAccess.network),
                alwaysConverts: true
            ) { [weak self] media in
                guard let self, self.isCurrent(current, .casting) else { return }
                guard let media else {
                    guard subtitles != nil, let mediaURL else {
                        self.reject()
                        return
                    }
                    self.reportMissingSubtitles(current)
                    self.open(mediaURL, headers: AirPlayMediaSupport.headers(headersJson), title: title, current)
                    return
                }
                self.open(media.url, headers: [:], title: title, current)
                if self.subtitleStyle != openingStyle { self.restyleSubtitles() }
            }
        }
        guard let mediaURL, subtitles == nil else {
            conversion()
            return
        }
        convert = conversion
        open(mediaURL, headers: AirPlayMediaSupport.headers(headersJson), title: title, current)
    }

    private func open(_ mediaURL: URL, headers: [String: String], title: String, _ current: Int) {
        let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let item = AVPlayerItem(asset: AVURLAsset(url: mediaURL, options: options))
        let metadata = AVMutableMetadataItem()
        metadata.identifier = .commonIdentifierTitle
        metadata.value = title as NSString
        metadata.extendedLanguageTag = "und"
        item.externalMetadata = [metadata]
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        self.player = player
        observe(player, item, current)
        player.play()
        after(Self.readyTimeout, current) { [weak player] bridge in
            guard let player, bridge.player === player, !bridge.hasStarted else { return }
            if let convert = bridge.convert {
                bridge.releasePlayer()
                convert()
            } else {
                bridge.reject()
            }
        }
    }

    func play() {
        guard let player else { return }
        if let item = player.currentItem, item.duration.isNumeric, item.currentTime() >= item.duration {
            player.seek(to: .zero)
        }
        player.play()
    }

    func pause() {
        recovery.paused()
        player?.pause()
    }

    func seekTo(positionMs: Int64) {
        guard hasStarted else {
            startPositionMs = max(0, positionMs)
            notifyChanged()
            return
        }
        stall.reset()
        recovery.moved(to: positionMs)
        player?.seek(to: CMTime(value: max(0, positionMs), timescale: 1000)) { [weak self] _ in
            DispatchQueue.main.async { self?.notifyChanged() }
        }
    }

    func isCasting() -> Bool { phase == .casting }

    func getPositionMs() -> Int64 {
        guard hasStarted, let seconds = player?.currentTime().seconds, seconds.isFinite else { return startPositionMs }
        return max(0, Int64(seconds * 1000))
    }

    func getDurationMs() -> Int64 {
        guard let seconds = player?.currentItem?.duration.seconds, seconds.isFinite else { return 0 }
        return Int64(seconds * 1000)
    }

    func getIsPlaying() -> Bool { player.map { $0.timeControlStatus != .paused } ?? false }

    func getReceiverBitsPerSecond() -> Int64 { source.receiverBitsPerSecond }

    func getIsBuffering() -> Bool {
        phase == .casting && (!hasStarted || player?.timeControlStatus == .waitingToPlayAtSpecifiedRate)
    }

    func destroy() {
        endSession()
        listenerRef = nil
    }

    private func waitForRoute(_ current: Int) {
        isAwaitingRoute = true
        routeChanged()
        after(Self.routeTimeout, current) { bridge in
            guard bridge.phase == .choosing else { return }
            bridge.endSession()
            bridge.notifyChanged()
        }
    }

    private func routeChanged() {
        let name = AirPlayRoutePicker.activeRouteName
        let supportsVideo = name.flatMap(AirPlayReceiverBrowser.shared.supportsVideo)
        switch phase {
        case .choosing where isAwaitingRoute:
            if let name { adoptRoute(name) }
        case .idle:
            let session = AVAudioSession.sharedInstance()
            guard adoption.shouldAdopt(route: name, supportsVideo: supportsVideo), let name,
                  session.category == .playback, !CastAudioHold.isActive else { return }
            adoptRoute(name)
        default:
            break
        }
    }

    private func adoptRoute(_ name: String) {
        isAwaitingRoute = false
        attempt += 1
        adoption.reset()
        VideoRouteSession.prepareForReceiver()
        routeName = name
        phase = .connected
        notifyChanged()
    }

    private func decline(_ failure: CastFailureCode) {
        adoption.decline()
        let supportsVideo = AirPlayReceiverBrowser.shared.supportsVideo(routeName)
        if supportsVideo == true || failure != .noVideo { VideoRouteSession.keepLocalIfRouted() }
    }

    private func observe(_ player: AVPlayer, _ item: AVPlayerItem, _ current: Int) {
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async { self?.handleStatus(item, current) }
            },
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                DispatchQueue.main.async { self?.notifyChanged() }
            },
            player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.handleExternalChange(current) }
            },
        ]
        itemObservers = [
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                guard let self, self.isCurrent(current, .casting) else { return }
                self.reject()
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 2), queue: .main
        ) { [weak self] _ in self?.notifyChanged() }
        watchSpeed(current)
    }

    private func watchSpeed(_ current: Int) {
        after(1, current) { bridge in
            guard bridge.player != nil else { return }
            bridge.grace.hold()
            let isStalled = bridge.hasStarted && bridge.stall.advance(
                isBuffering: bridge.getIsBuffering(),
                isSlow: bridge.source.isTooSlow || bridge.isReceiverFull,
                now: ProcessInfo.processInfo.systemUptime
            )
            if !bridge.hasReportedSlowness, bridge.isReceiverFull || !bridge.source.isUnreachable,
               isStalled || (!bridge.hasStarted && (bridge.source.isTooSlow || bridge.isReceiverFull)) {
                bridge.hasReportedSlowness = true
                bridge.listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
            }
            if bridge.hasStarted {
                bridge.recovery.observe(positionMs: bridge.getPositionMs(), isPlaying: bridge.player?.timeControlStatus == .playing)
                if bridge.followAddress() { return }
            }
            bridge.watchSpeed(current)
        }
    }

    private func followAddress() -> Bool {
        guard source.hasMoved, getIsPlaying(), let reload else { return false }
        CastDiary.note("NuvioAirPlay: this device changed address, sending the video again")
        let kept = recovery
        reload(getPositionMs())
        recovery = kept
        return true
    }

    private func resumeSource() -> Bool {
        guard hasStarted, let reload, let positionMs = recovery.resumePosition() else { return false }
        CastDiary.note("NuvioAirPlay: playback lost, sending it again")
        let kept = recovery
        reload(positionMs)
        recovery = kept
        if recovery.isUnstable { reportInstability() }
        return true
    }

    private func reportInstability() {
        CastDiary.note("NuvioAirPlay: this video keeps restarting")
        DispatchQueue.main.async { [weak self] in
            self?.listenerRef?.onCastFailure(code: CastFailureCode.sourceTooSlow.rawValue)
        }
    }

    private var isReceiverFull: Bool { source.isReceiverFull(at: hasStarted ? getPositionMs() : startPositionMs, isOpening: !hasStarted) }

    private func waitForReceiver() -> Bool {
        guard !hasStarted, let reload, recovery.canKeepWaiting(), source.isUnreachable, !isReceiverFull else { return false }
        CastDiary.note("NuvioAirPlay: receiver cannot reach this device, waiting")
        recovery.waitForReceiver()
        attempt += 1
        closePlayer()
        notifyChanged()
        after(CastRecovery.retryInterval, attempt) { bridge in
            guard bridge.phase == .casting else { return }
            let kept = bridge.recovery
            reload(bridge.startPositionMs)
            bridge.recovery = kept
        }
        return true
    }

    private func reject() {
        guard !resumeSource(), !waitForReceiver() else { return }
        attempt += 1
        if hasStarted { startPositionMs = getPositionMs() }
        hasStarted = false
        closePlayer()
        notifyChanged()
        after(Self.replacementTimeout, attempt) { $0.disconnect() }
        listenerRef?.onCastFailure(code: CastFailureCode.sourceRejected.rawValue)
    }

    private func handleStatus(_ item: AVPlayerItem, _ current: Int) {
        guard isCurrent(current, .casting) else { return }
        if item.status == .failed {
            CastDiary.note("NuvioAirPlay: player failed (%ld, unreachable %d)", (item.error as NSError?)?.code ?? 0, source.isUnreachable ? 1 : 0)
            if let convert, AirPlayMediaSupport.isFormatError(item.error) {
                releasePlayer()
                convert()
                return
            }
            reject()
            return
        }
        guard item.status == .readyToPlay, !hasStarted else { return }
        if showsSubtitles { selectSubtitles(item) }
        let begin = { [weak self] in
            guard let self, self.isCurrent(current, .casting), !self.hasStarted else { return }
            CastDiary.note("NuvioAirPlay: playing")
            self.hasStarted = true
            self.player?.play()
            self.notifyChanged()
            self.after(Self.externalTimeout, current) { bridge in
                if !bridge.hasBeenExternal { bridge.fail(.noVideo) }
            }
        }
        guard startPositionMs > 0 else {
            begin()
            return
        }
        player?.seek(to: CMTime(value: startPositionMs, timescale: 1000)) { _ in DispatchQueue.main.async(execute: begin) }
    }

    private func selectSubtitles(_ item: AVPlayerItem) {
        item.asset.loadMediaSelectionGroup(for: .legible) { group, _ in
            DispatchQueue.main.async { [weak self, weak item] in
                guard let self, let item, let group, group.options.indices.contains(self.subtitleSlot) else { return }
                item.textStyleRules = self.textStyleRules
                item.select(group.options[self.subtitleSlot], in: group)
            }
        }
    }

    private var textStyleRules: [AVTextStyleRule]? {
        guard subtitleStyle != .standard else { return nil }
        let size = [kCMTextMarkupAttribute_RelativeFontSize as String: subtitleStyle.scale * 100]
        return AVTextStyleRule(textMarkupAttributes: size).map { [$0] }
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
        restyleSubtitles()
    }

    private func restyleSubtitles() {
        guard phase == .casting, showsSubtitles, let slot = source.restyle(subtitleStyle) else { return }
        subtitleSlot = slot
        if hasStarted, let item = player?.currentItem { selectSubtitles(item) }
    }

    private func reportMissingSubtitles(_ current: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent(current, .casting) else { return }
            self.listenerRef?.onCastFailure(code: CastFailureCode.subtitles.rawValue)
        }
    }

    private func handleExternalChange(_ current: Int) {
        guard isCurrent(current, .casting), let player else { return }
        if player.isExternalPlaybackActive {
            hasBeenExternal = true
            if let loss {
                CastDiary.note("NuvioAirPlay: receiver back after %.0f s", CastRecovery.now - loss.at)
                self.loss = nil
                if loss.wasPlaying { player.play() }
            }
        } else if hasBeenExternal, loss == nil {
            CastDiary.note(
                "NuvioAirPlay: receiver gone (background %d, wifi %d, playing %d, other audio %d)",
                CastPulse.isInBackground ? 1 : 0,
                CastPulse.shared.hasWifi ? 1 : 0,
                player.timeControlStatus == .paused ? 0 : 1,
                AVAudioSession.sharedInstance().isOtherAudioPlaying ? 1 : 0
            )
            loss = (CastRecovery.now, player.timeControlStatus != .paused)
            waitForExternal(current)
        }
        notifyChanged()
    }

    static func lossGrace(hasWifi: Bool, isInBackground: Bool) -> TimeInterval {
        guard hasWifi else { return networkLossGrace }
        return isInBackground ? backgroundLossGrace : externalLossGrace
    }

    private func waitForExternal(_ current: Int) {
        after(1, current) { bridge in
            guard let loss = bridge.loss else { return }
            let limit = Self.lossGrace(hasWifi: CastPulse.shared.hasWifi, isInBackground: CastPulse.isInBackground)
            let elapsed = CastRecovery.now - loss.at
            guard elapsed >= limit else {
                bridge.recovery.waitForReceiver()
                if elapsed >= Self.externalLossGrace { bridge.player?.pause() }
                bridge.waitForExternal(current)
                return
            }
            CastDiary.note("NuvioAirPlay: receiver did not come back")
            bridge.disconnect()
        }
    }

    private func fail(_ failure: CastFailureCode) {
        endSession()
        decline(failure)
        notifyChanged()
        listenerRef?.onCastFailure(code: failure.rawValue)
    }

    private func endSession() {
        attempt += 1
        phase = .idle
        isAwaitingRoute = false
        routePicker.cancel()
        closePlayer()
    }

    private func closePlayer() {
        convert = nil
        source.stop()
        releasePlayer()
    }

    private func releasePlayer() {
        loss = nil
        observations.forEach { $0.invalidate() }
        observations = []
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers = []
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        grace.release()
    }

    private func isCurrent(_ value: Int, _ expected: Phase) -> Bool { attempt == value && phase == expected }

    private func after(_ delay: TimeInterval, _ current: Int, _ action: @escaping (NuvioAirPlayBridgeImpl) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.attempt == current else { return }
            action(self)
        }
    }

    private func notifyChanged() { listenerRef?.onCastStateChanged() }
}
