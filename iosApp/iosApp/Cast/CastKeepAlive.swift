import AVFoundation

final class CastKeepAlive {
    private var player: AVAudioPlayer?
    private var observer: NSObjectProtocol?
    private let audioHold = CastAudioHold()

    func start() {
        DispatchQueue.main.async { [self] in
            guard player == nil else { return }
            audioHold.isHeld = true
            player = try? AVAudioPlayer(data: Self.silence)
            player?.numberOfLoops = -1
            observer = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if type == AVAudioSession.InterruptionType.ended.rawValue { self?.play() }
            }
            play()
        }
    }

    func stop() {
        DispatchQueue.main.async { [self] in
            player?.stop()
            player = nil
            audioHold.isHeld = false
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
        }
    }

    private func play() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback { try? session.setCategory(.playback) }
        try? session.setActive(true)
        if player?.play() != true { NSLog("NuvioCast: background audio could not start") }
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
