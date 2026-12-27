import Foundation

struct CastReceiverMedia {
    let url: URL
    let contentType: String
    let isConverted: Bool
}

final class CastReceiverSource {
    private static let playlistType = "application/x-mpegURL"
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
        let deliver: (CastReceiverMedia?) -> Void = { media in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.cancelOpening = nil
                completion(media ?? (alwaysConverts ? nil : self.original(url, contentType, headersJson, access)))
            }
        }
        guard contentType != Self.playlistType, contentType != "application/dash+xml",
              let access, let address = CastMediaServer.wifiAddress() else {
            deliver(nil)
            return
        }
        queue.async { [weak self] in
            let remuxer = Self.open(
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
                deliver(nil)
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
                    })
                }
            }
        }
    }

    var isTooSlow: Bool { server?.isTooSlow == true }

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

    private static func open(
        url: String,
        headers: [String: String],
        audio: CastAudioChoice,
        always: Bool,
        onCreate: (@escaping () -> Void) -> Void
    ) -> CastRemuxer? {
        var isCancelled = { false }
        for attempt in 1...openingAttempts where !isCancelled() {
            do {
                return try CastRemuxer.open(url: url, headers: headers, audio: audio, always: always) { cancel, wasCancelled in
                    isCancelled = wasCancelled
                    onCreate(cancel)
                }
            } catch CastRemuxError.unsupported {
                return nil
            } catch {
                NSLog("NuvioCast: source did not open (attempt %ld)", attempt)
                if attempt < openingAttempts { Thread.sleep(forTimeInterval: 1) }
            }
        }
        return nil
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
