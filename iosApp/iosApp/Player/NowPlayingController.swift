import Foundation
import UIKit
import MediaPlayer

protocol NowPlayingOwner: AnyObject {
    var isSystemPlaying: Bool { get }
    func requestSystemPlaying(_ playing: Bool)
    func requestSystemSeekTo(_ positionMs: Int64)
    func requestSystemSeekBy(_ offsetMs: Int64, exact: Bool)
}

struct NowPlayingMetadata: Equatable {
    var title: String?
    var subtitle: String?
    var artworkUrl: String?
}

final class PlayerNowPlayingController {
    static let currentDidChange = Notification.Name("PlayerNowPlayingController.currentDidChange")
    private(set) static var current: ObjectIdentifier?
    private(set) static var latestMetadata: NowPlayingMetadata?

    private struct PlaybackState {
        var isPlaying: Bool = false
        var positionMs: Int64 = 0
        var durationMs: Int64 = 0
        var playbackSpeed: Float = 1.0
        var sampledAt: TimeInterval = ProcessInfo.processInfo.systemUptime
    }

    private struct RemoteCommandTarget {
        let command: MPRemoteCommand
        let token: Any
    }

    private weak var owner: NowPlayingOwner?
    private var isInvalidated = false
    private var metadata = NowPlayingMetadata()
    private var playbackState = PlaybackState()
    private var publishedPlaybackState = PlaybackState()
    private var currentArtworkImage: UIImage?
    private var currentArtworkURL: String?
    private var artworkTask: URLSessionDataTask?
    private var remoteTargets: [RemoteCommandTarget] = []
    private let artworkCache = NSCache<NSString, UIImage>()

    var isCurrent: Bool { Self.current == ObjectIdentifier(self) }

    init(owner: NowPlayingOwner) {
        self.owner = owner
        Self.current = ObjectIdentifier(self)
        NotificationCenter.default.post(name: Self.currentDidChange, object: nil)
        configureRemoteCommands()
    }

    deinit {
        invalidate()
    }

    func updateMetadata(
        title: String,
        subtitle: String?,
        artworkUrl: String?
    ) {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedArtworkUrl = artworkUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.latestMetadata = NowPlayingMetadata(
            title: normalizedTitle,
            subtitle: normalizedSubtitle,
            artworkUrl: normalizedArtworkUrl
        )

        if metadata.title == normalizedTitle,
           metadata.subtitle == normalizedSubtitle,
           currentArtworkURL == normalizedArtworkUrl {
            return
        }

        metadata.title = normalizedTitle
        metadata.subtitle = normalizedSubtitle

        if normalizedArtworkUrl != currentArtworkURL {
            currentArtworkURL = normalizedArtworkUrl
            currentArtworkImage = nil
            artworkTask?.cancel()
            artworkTask = nil

            guard let urlString = normalizedArtworkUrl, !urlString.isEmpty else {
                applyNowPlayingInfo()
                return
            }

            if let cached = artworkCache.object(forKey: urlString as NSString) {
                currentArtworkImage = cached
                applyNowPlayingInfo()
                return
            }

            guard let url = URL(string: urlString) else {
                applyNowPlayingInfo()
                return
            }

            let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let self else { return }
                guard let data, let image = UIImage(data: data) else { return }
                self.artworkCache.setObject(image, forKey: urlString as NSString)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.currentArtworkURL == urlString else { return }
                    self.currentArtworkImage = image
                    self.applyNowPlayingInfo()
                }
            }
            artworkTask = task
            task.resume()
        }

        applyNowPlayingInfo()
    }

    func syncPlayback(
        positionMs: Int64,
        durationMs: Int64,
        isPlaying: Bool,
        playbackSpeed: Float,
        force: Bool = false
    ) {
        let nextState = PlaybackState(
            isPlaying: isPlaying,
            positionMs: max(0, positionMs),
            durationMs: max(0, durationMs),
            playbackSpeed: playbackSpeed > 0 ? playbackSpeed : 1.0
        )
        let elapsedMs = (nextState.sampledAt - publishedPlaybackState.sampledAt) * 1000
        let expectedPositionMs = Double(publishedPlaybackState.positionMs) +
            (publishedPlaybackState.isPlaying ? elapsedMs * Double(publishedPlaybackState.playbackSpeed) : 0)
        let positionJumped = abs(Double(nextState.positionMs) - expectedPositionMs) >= 1_000
        let shouldPublish = force || playbackState.isPlaying != nextState.isPlaying ||
            playbackState.durationMs != nextState.durationMs ||
            playbackState.playbackSpeed != nextState.playbackSpeed ||
            positionJumped
        playbackState = nextState
        guard shouldPublish else { return }
        applyNowPlayingInfo()
    }

    var isStale: Bool {
        ProcessInfo.processInfo.systemUptime - publishedPlaybackState.sampledAt >= 5
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        currentArtworkImage = nil
        currentArtworkURL = nil
        metadata = NowPlayingMetadata()
        playbackState = PlaybackState()
        publishedPlaybackState = PlaybackState()
        let identifier = ObjectIdentifier(self)
        let clearInfo = {
            guard Self.current == nil || Self.current == identifier else { return }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
        }
        if Thread.isMainThread { clearInfo() } else { DispatchQueue.main.async(execute: clearInfo) }
    }

    func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        let wasCurrent = isCurrent
        if wasCurrent { Self.current = nil }
        clear()
        removeRemoteCommandTargets()
        guard wasCurrent else { return }
        disableRemoteCommands()
        NotificationCenter.default.post(name: Self.currentDidChange, object: nil)
    }

    private func applyNowPlayingInfo() {
        guard !isInvalidated, let title = metadata.title, !title.isEmpty else { return }

        let buildInfo = {
            var info: [String: Any] = [:]
            info[MPMediaItemPropertyTitle] = title
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
            if let subtitle = self.metadata.subtitle, !subtitle.isEmpty {
                info[MPMediaItemPropertyArtist] = subtitle
            }
            if self.playbackState.durationMs > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = Double(self.playbackState.durationMs) / 1000.0
            }
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(self.playbackState.positionMs) / 1000.0
            info[MPNowPlayingInfoPropertyPlaybackRate] = Double(
                self.playbackState.isPlaying ? self.playbackState.playbackSpeed : 0.0
            )
            info[MPNowPlayingInfoPropertyIsLiveStream] = self.playbackState.durationMs <= 0
            if let artwork = self.currentArtworkImage {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
            }

            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            MPNowPlayingInfoCenter.default().playbackState = self.playbackState.isPlaying ? .playing : .paused
            self.publishedPlaybackState = self.playbackState
            self.publishedPlaybackState.sampledAt = ProcessInfo.processInfo.systemUptime
        }

        if Thread.isMainThread {
            buildInfo()
        } else {
            DispatchQueue.main.async(execute: buildInfo)
        }
    }

    private func configureRemoteCommands() {
        guard remoteTargets.isEmpty else { return }

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]

        remoteTargets.append(
            RemoteCommandTarget(
                command: center.playCommand,
                token: center.playCommand.addTarget { [weak self] _ in
                    DispatchQueue.main.async { self?.owner?.requestSystemPlaying(true) }
                    return .success
                }
            )
        )
        remoteTargets.append(
            RemoteCommandTarget(
                command: center.pauseCommand,
                token: center.pauseCommand.addTarget { [weak self] _ in
                    DispatchQueue.main.async { self?.owner?.requestSystemPlaying(false) }
                    return .success
                }
            )
        )
        remoteTargets.append(
            RemoteCommandTarget(
                command: center.togglePlayPauseCommand,
                token: center.togglePlayPauseCommand.addTarget { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let owner = self?.owner else { return }
                        owner.requestSystemPlaying(!owner.isSystemPlaying)
                    }
                    return .success
                }
            )
        )
        remoteTargets.append(
            RemoteCommandTarget(
                command: center.skipForwardCommand,
                token: center.skipForwardCommand.addTarget { [weak self] event in
                    guard let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
                    DispatchQueue.main.async {
                        self?.owner?.requestSystemSeekBy(Int64(event.interval * 1000.0), exact: true)
                    }
                    return .success
                }
            )
        )
        remoteTargets.append(
            RemoteCommandTarget(
                command: center.skipBackwardCommand,
                token: center.skipBackwardCommand.addTarget { [weak self] event in
                    guard let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
                    DispatchQueue.main.async {
                        self?.owner?.requestSystemSeekBy(-Int64(event.interval * 1000.0), exact: true)
                    }
                    return .success
                }
            )
        )
        remoteTargets.append(
            RemoteCommandTarget(
                command: center.changePlaybackPositionCommand,
                token: center.changePlaybackPositionCommand.addTarget { [weak self] event in
                    guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                    DispatchQueue.main.async {
                        self?.owner?.requestSystemSeekTo(Int64(event.positionTime * 1000.0))
                    }
                    return .success
                }
            )
        )
    }

    private func removeRemoteCommandTargets() {
        guard !remoteTargets.isEmpty else { return }

        remoteTargets.forEach { target in
            target.command.removeTarget(target.token)
        }
        remoteTargets.removeAll(keepingCapacity: false)
    }

    private func disableRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = false
        center.pauseCommand.isEnabled = false
        center.togglePlayPauseCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
    }
}
