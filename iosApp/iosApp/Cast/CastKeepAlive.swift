import AVFoundation
import UIKit

final class CastKeepAlive {
    private static let checkInterval: TimeInterval = 2

    private(set) var player: AVAudioPlayer?
    private var watchdog: Timer?
    private var lastDeviceTime: TimeInterval = 0
    private let grace = BackgroundGrace()
    private var observers: [NSObjectProtocol] = []
    private let audioHold = CastAudioHold()
    private var isInterrupted = false
    private var restoreSession: (() -> Void)?
    private var blockedAt: TimeInterval?
    private var hasNotedStop = false
    private let blockedTime: TimeInterval
    private let starts: (AVAudioPlayer) -> Bool

    init(blockedTime: TimeInterval = 10, starts: @escaping (AVAudioPlayer) -> Bool = { $0.play() }) {
        self.blockedTime = blockedTime
        self.starts = starts
    }

    func start() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [self] in start() }
            return
        }
        guard player == nil else { return }
        audioHold.isHeld = true
        VideoRouteSession.keepLocalIfRouted()
        player = Self.makePlayer()
        observers = [
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                self?.interruptionChanged(isInterrupted: type == AVAudioSession.InterruptionType.began.rawValue)
            },
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.player != nil else { return }
                self.player = Self.makePlayer()
                self.play()
            },
            NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                if self?.player?.isPlaying == false { self?.play() }
            },
        ]
        lastDeviceTime = 0
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        grace.hold()
        play()
        CastPulse.shared.start(self) { [weak self] in self?.revive() }
    }

    func stop() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [self] in stop() }
            return
        }
        CastPulse.shared.stop(self)
        watchdog?.invalidate()
        watchdog = nil
        grace.release()
        player?.stop()
        player = nil
        blockedAt = nil
        hasNotedStop = false
        endInterruption()
        audioHold.isHeld = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private static func makePlayer() -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(data: silence)
        player?.numberOfLoops = -1
        return player
    }

    private func check() {
        let time = player?.deviceCurrentTime ?? 0
        let isRunning = player?.isPlaying == true && time > lastDeviceTime
        lastDeviceTime = time
        grace.hold()
        guard !isRunning else {
            hasNotedStop = false
            leaveBlock()
            return
        }
        if !hasNotedStop { CastDiary.note("NuvioCast: background audio stopped") }
        hasNotedStop = true
        if isInterrupted {
            playAlongside()
        } else {
            self.player = Self.makePlayer()
            lastDeviceTime = 0
            play()
        }
    }

    private func leaveBlock() {
        guard let blockedAt, CastRecovery.now - blockedAt > blockedTime,
              !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return }
        interruptionChanged(isInterrupted: false)
    }

    private func revive() {
        guard player != nil else { return }
        player?.stop()
        player = Self.makePlayer()
        lastDeviceTime = 0
        if isInterrupted { playAlongside() } else { play() }
    }

    private func interruptionChanged(isInterrupted: Bool) {
        guard player != nil else { return }
        guard isInterrupted else {
            blockedAt = nil
            endInterruption()
            play()
            return
        }
        if !self.isInterrupted {
            let session = AVAudioSession.sharedInstance()
            let (category, mode, policy, options) =
                (session.category, session.mode, session.routeSharingPolicy, session.categoryOptions)
            restoreSession = { try? session.setCategory(category, mode: mode, policy: policy, options: options) }
        }
        self.isInterrupted = true
        playAlongside()
    }

    private func endInterruption() {
        guard isInterrupted else { return }
        isInterrupted = false
        restoreSession?()
        restoreSession = nil
    }

    private func playAlongside() {
        guard isInterrupted, player != nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
        if let player { _ = starts(player) }
    }

    private func play() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback { try? session.setCategory(.playback) }
        try? session.setActive(true)
        guard let player, !starts(player) else { return }
        CastDiary.note("NuvioCast: background audio blocked, playing alongside")
        blockedAt = CastRecovery.now
        interruptionChanged(isInterrupted: true)
    }

    private static let silence: Data = {
        let rate: UInt32 = 8_000
        let size = rate * 2
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var wave = Data("RIFF".utf8)
        wave.append(bytes(36 + size))
        wave.append(Data("WAVEfmt ".utf8))
        wave.append(bytes(UInt32(16)))
        wave.append(bytes(UInt16(1)))
        wave.append(bytes(UInt16(1)))
        wave.append(bytes(rate))
        wave.append(bytes(rate * 2))
        wave.append(bytes(UInt16(2)))
        wave.append(bytes(UInt16(16)))
        wave.append(Data("data".utf8))
        wave.append(bytes(size))
        wave.append(Data(count: Int(size)))
        return wave
    }()
}
