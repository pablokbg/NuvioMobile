import Foundation

struct CastReceiverMedia {
    let url: URL
    let contentType: String
    let isConverted: Bool
}

final class CastReceiverSource {
    static let playlistType = "application/x-mpegURL"
    private static let openingAttempts = 3

    private let queue = DispatchQueue(label: "com.nuvio.cast.receiver-source", qos: .userInitiated)
    private var generation = 0
    private var server: CastHLSServer?
    private var cancelOpening: (() -> Void)?
    private let proxy = CastHttpProxy()

    func prepare(
        url: String,
        contentType: String,
        headersJson: String,
        audio: CastAudioChoice,
        subtitles: CastSubtitles? = nil,
        listsSubtitles: Bool = false,
        subtitleStyle: CastSubtitleStyle = .standard,
        startMs: Int64 = 0,
        announcesStart: Bool = false,
        access: CastServerAccess?,
        alwaysConverts: Bool = false,
        completion: @escaping (CastReceiverMedia?) -> Void
    ) {
        stop()
        let current = generation
        let deliver: (CastReceiverMedia?, Bool) -> Void = { media, isPlayable in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.cancelOpening = nil
                completion(media ?? (alwaysConverts || !isPlayable ? nil : self.original(url, contentType, headersJson, access)))
            }
        }
        guard contentType != Self.playlistType, contentType != "application/dash+xml",
              let access, let address = CastMediaServer.wifiAddress() else {
            deliver(nil, true)
            return
        }
        queue.async { [weak self] in
            let (remuxer, isPlayable) = Self.open(
                url: url,
                headers: AirPlayMediaSupport.headers(headersJson),
                audio: audio,
                always: alwaysConverts || subtitles != nil,
                onCreate: { cancel in
                    DispatchQueue.main.async {
                        guard let self, self.generation == current else {
                            cancel()
                            return
                        }
                        self.cancelOpening = cancel
                    }
                }
            )
            guard let remuxer,
                  let server = CastHLSServer(
                      remuxer: remuxer,
                      subtitles: subtitles,
                      listsSubtitles: listsSubtitles,
                      subtitleStyle: subtitleStyle,
                      startMs: startMs,
                      announcesStart: announcesStart,
                      access: access,
                      localAddress: address
                  ) else {
                deliver(nil, isPlayable)
                return
            }
            DispatchQueue.main.async {
                guard let self, self.generation == current else {
                    server.stop()
                    return
                }
                self.server = server
                server.start { value in
                    deliver(value.flatMap(URL.init(string:)).map { address in
                        CastReceiverMedia(url: address, contentType: Self.playlistType, isConverted: true)
                    }, true)
                }
            }
        }
    }

    var isTooSlow: Bool { server?.isTooSlow == true }

    func isReceiverFull(at positionMs: Int64, isOpening: Bool) -> Bool {
        let silence = isOpening ? CastHLSServer.openingSilence : CastHLSServer.playingSilence
        return server?.isReceiverFull(at: positionMs, silence: silence) == true
    }

    func nextStartMs(after positionMs: Int64) -> Int64? { server?.nextStartMs(after: positionMs) }

    func needsReload(from positionMs: Int64, to targetMs: Int64) -> Bool {
        server?.needsReload(from: positionMs, to: targetMs) == true
    }

    var hasMoved: Bool { server?.hasMoved == true }

    var isUnreachable: Bool { server?.isUnreachable == true }

    func startMs(near positionMs: Int64) -> Int64 { server?.startMs(near: positionMs) ?? positionMs }

    var receiverBitsPerSecond: Int64 { server?.receiverBitsPerSecond ?? 0 }

    func restyle(_ style: CastSubtitleStyle) -> Int? { server?.restyle(style) }

    func replaceSubtitles(_ subtitles: CastSubtitles) -> Int? { server?.replaceSubtitles(subtitles) }

    func hideSubtitles() { server?.hideSubtitles() }

    func stop() {
        generation += 1
        cancelOpening?()
        cancelOpening = nil
        server?.stop()
        server = nil
        proxy.stop()
    }

    static func open(
        url: String,
        headers: [String: String],
        audio: CastAudioChoice,
        support: CastAudioSupport = .standard,
        always: Bool,
        onCreate: (@escaping () -> Void) -> Void
    ) -> (remuxer: CastRemuxer?, isPlayable: Bool) {
        var isCancelled = { false }
        for attempt in 1...openingAttempts where !isCancelled() {
            do {
                let remuxer = try CastRemuxer.open(url: url, headers: headers, audio: audio, support: support, always: always) {
                    isCancelled = $1
                    onCreate($0)
                }
                return (remuxer, true)
            } catch CastRemuxError.unsupported {
                return (nil, true)
            } catch CastRemuxError.unplayableVideo {
                return (nil, false)
            } catch {
                CastDiary.note("NuvioCast: source did not open (attempt %ld)", attempt)
                if attempt < openingAttempts { Thread.sleep(forTimeInterval: 1) }
            }
        }
        return (nil, true)
    }

    private func original(
        _ url: String,
        _ contentType: String,
        _ headersJson: String,
        _ access: CastServerAccess?
    ) -> CastReceiverMedia? {
        let address = access.flatMap { proxy.address(for: url, headersJson: headersJson, access: $0) } ?? url
        return URL(string: address).map { CastReceiverMedia(url: $0, contentType: contentType, isConverted: false) }
    }
}
