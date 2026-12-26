import Foundation

struct CastReceiverMedia {
    let url: URL
    let contentType: String
    let isConverted: Bool
    var subtitlesURL: URL?
}

final class CastReceiverSource {
    private static let playlistType = "application/x-mpegURL"

    private let queue = DispatchQueue(label: "com.nuvio.cast.receiver-source", qos: .userInitiated)
    private var generation = 0
    private var server: CastHLSServer?
    private var cancelOpening: (() -> Void)?

    func prepare(
        url: String,
        contentType: String,
        headersJson: String,
        audio: CastAudioChoice,
        subtitles: CastSubtitles? = nil,
        listsSubtitles: Bool = false,
        subtitleStyle: CastSubtitleStyle = .standard,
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
                completion(media ?? (alwaysConverts ? nil : Self.original(url, contentType, headersJson)))
            }
        }
        guard contentType != Self.playlistType, contentType != "application/dash+xml",
              let access, let address = CastMediaServer.wifiAddress() else {
            deliver(nil)
            return
        }
        queue.async { [weak self] in
            let remuxer = try? CastRemuxer.open(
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
                        CastReceiverMedia(
                            url: address,
                            contentType: Self.playlistType,
                            isConverted: true,
                            subtitlesURL: subtitles.map { _ in
                                address.deletingLastPathComponent().appending(path: "subtitles.vtt")
                            }
                        )
                    })
                }
            }
        }
    }

    func restyle(_ style: CastSubtitleStyle) -> Int? { server?.restyle(style) }

    func stop() {
        generation += 1
        cancelOpening?()
        cancelOpening = nil
        server?.stop()
        server = nil
    }

    private static func original(_ url: String, _ contentType: String, _ headersJson: String) -> CastReceiverMedia? {
        let address = CastHttpProxy.shared.rewriteIfNeeded(url: url, headersJson: headersJson) ?? url
        return URL(string: address).map { CastReceiverMedia(url: $0, contentType: contentType, isConverted: false) }
    }
}
