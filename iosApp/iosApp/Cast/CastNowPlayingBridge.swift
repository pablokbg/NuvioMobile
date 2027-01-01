import ComposeApp
import Foundation
import UIKit

final class CastNowPlayingBridge: NSObject, NuvioCastBridge, CastBridgeListener, NowPlayingOwner {
    private let bridge: any NuvioCastBridge
    private weak var listenerRef: CastBridgeListener?
    private var controller: PlayerNowPlayingController?
    private var metadata: NowPlayingMetadata?
    private var followsPlayer = false
    private var observer: NSObjectProtocol?
    private var pauses = CastPauses()

    init(wrapping bridge: any NuvioCastBridge) {
        self.bridge = bridge
        super.init()
        bridge.setListener(listener: self)
        observer = NotificationCenter.default.addObserver(
            forName: PlayerNowPlayingController.currentDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in self?.currentChanged() }
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    private func currentChanged() {
        if controller?.isCurrent == false { release() }
        if PlayerNowPlayingController.current != nil { followsPlayer = false }
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    private func release() {
        let released = controller
        controller = nil
        released?.invalidate()
    }

    private func refresh() {
        guard bridge.isCasting() else {
            pauses = CastPauses()
            release()
            return
        }
        let pause = pauses.observe(isLoading: bridge.getIsBuffering(), supply: CastPulse.shared.supply, now: CastRecovery.now)
        if let pause { CastDiary.note("CastPulse: %@", pause) }
        if controller == nil {
            guard PlayerNowPlayingController.current == nil else {
                if followsPlayer { metadata = PlayerNowPlayingController.latestMetadata ?? metadata }
                return
            }
            guard let metadata, let title = metadata.title else { return }
            UIApplication.shared.beginReceivingRemoteControlEvents()
            let created = PlayerNowPlayingController(owner: self)
            controller = created
            created.updateMetadata(title: title, subtitle: metadata.subtitle, artworkUrl: metadata.artworkUrl)
        }
        guard let controller else { return }
        controller.syncPlayback(
            positionMs: bridge.getPositionMs(),
            durationMs: bridge.getDurationMs(),
            isPlaying: bridge.getIsPlaying(),
            playbackSpeed: 1,
            force: controller.isStale
        )
    }

    // MARK: NowPlayingOwner

    var isSystemPlaying: Bool { bridge.getIsPlaying() }

    func requestSystemPlaying(_ playing: Bool) {
        if playing { bridge.play() } else { bridge.pause() }
    }

    func requestSystemSeekTo(_ positionMs: Int64) {
        bridge.seekTo(positionMs: max(0, positionMs))
    }

    func requestSystemSeekBy(_ offsetMs: Int64, exact: Bool) {
        requestSystemSeekTo(bridge.getPositionMs() + offsetMs)
    }

    // MARK: CastBridgeListener

    func onCastStateChanged() {
        listenerRef?.onCastStateChanged()
        if Thread.isMainThread { refresh() } else { DispatchQueue.main.async { [weak self] in self?.refresh() } }
    }

    func onCastFailure(code: Int32) {
        let reason = CastFailureCode(rawValue: code).map { "\($0)" } ?? "\(code)"
        CastDiary.note("CastPulse: cast failure (%@)", reason)
        listenerRef?.onCastFailure(code: code)
    }

    // MARK: NuvioCastBridge

    func setListener(listener: CastBridgeListener?) { listenerRef = listener }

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
        followsPlayer = true
        metadata = NowPlayingMetadata(title: title, subtitle: nil, artworkUrl: posterUrl)
        bridge.loadMedia(
            url: url,
            title: title,
            subtitle: subtitle,
            posterUrl: posterUrl,
            contentType: contentType,
            startPositionMs: startPositionMs,
            headersJson: headersJson,
            audioTrackIndex: audioTrackIndex,
            audioLanguage: audioLanguage,
            subtitleUrl: subtitleUrl,
            subtitleTrackIndex: subtitleTrackIndex,
            subtitleLanguage: subtitleLanguage,
            subtitleDelayMs: subtitleDelayMs
        )
    }

    func setSubtitleStyle(
        textColor: Int32,
        backgroundColor: Int32,
        outlineColor: Int32,
        fontSizeSp: Int32,
        bold: Bool,
        bottomOffset: Int32
    ) {
        bridge.setSubtitleStyle(
            textColor: textColor,
            backgroundColor: backgroundColor,
            outlineColor: outlineColor,
            fontSizeSp: fontSizeSp,
            bold: bold,
            bottomOffset: bottomOffset
        )
    }

    func startDiscovery() { bridge.startDiscovery() }
    func stopDiscovery() { bridge.stopDiscovery() }
    func getDeviceCount() -> Int32 { bridge.getDeviceCount() }
    func getDeviceId(at: Int32) -> String { bridge.getDeviceId(at: at) }
    func getDeviceName(at: Int32) -> String { bridge.getDeviceName(at: at) }
    func getDeviceModel(at: Int32) -> String { bridge.getDeviceModel(at: at) }
    func getDeviceAddress(at: Int32) -> String { bridge.getDeviceAddress(at: at) }
    func watchReceivers(enabled: Bool) { bridge.watchReceivers(enabled: enabled) }
    func connect(deviceId: String) { bridge.connect(deviceId: deviceId) }
    func disconnect() { bridge.disconnect() }
    func getConnectionState() -> Int32 { bridge.getConnectionState() }
    func getConnectedDeviceId() -> String { bridge.getConnectedDeviceId() }
    func getConnectedDeviceName() -> String { bridge.getConnectedDeviceName() }
    func getConnectedDeviceAddress() -> String { bridge.getConnectedDeviceAddress() }
    func play() { bridge.play() }
    func pause() { bridge.pause() }
    func seekTo(positionMs: Int64) { bridge.seekTo(positionMs: positionMs) }
    func isCasting() -> Bool { bridge.isCasting() }
    func getPositionMs() -> Int64 { bridge.getPositionMs() }
    func getDurationMs() -> Int64 { bridge.getDurationMs() }
    func getIsPlaying() -> Bool { bridge.getIsPlaying() }
    func getIsBuffering() -> Bool { bridge.getIsBuffering() }
    func getReceiverBitsPerSecond() -> Int64 { bridge.getReceiverBitsPerSecond() }
    func destroy() { bridge.destroy() }
}
