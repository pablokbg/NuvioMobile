import Foundation

final class CastSubtitleDelivery {
    private static let patience: TimeInterval = 8
    private static let marginMs: Int64 = 20_000

    private let subtitles: CastSubtitles
    private let style: CastSubtitleStyle
    private let startMs: Int64
    private let queue = DispatchQueue(label: "com.nuvio.cast.subtitle-delivery")
    private var batch: CastSubtitleBatch?
    private var waiting: [(CastSubtitleBatch) -> Void] = []

    init(_ subtitles: CastSubtitles, style: CastSubtitleStyle, startMs: Int64) {
        self.subtitles = subtitles
        self.style = style
        self.startMs = startMs
    }

    func cancel() { subtitles.cancel() }

    func file(_ format: String, completion: @escaping (Data?) -> Void) {
        batch { [style] batch in
            guard !batch.cues.isEmpty else {
                completion(nil)
                return
            }
            let text = format == "ass"
                ? AdvancedSubtitleWriter.text(batch.cues, style: style)
                : CastSubtitleFormat.srt(batch.cues)
            completion(Data(text.utf8))
        }
    }

    func isMissingCues(at positionMs: Int64) -> Bool {
        guard let covered = queue.sync(execute: { batch?.covered }), covered != CastSubtitleBatch.everything else {
            return false
        }
        let isCovered = covered.contains(positionMs) && covered.contains(positionMs + Self.marginMs)
        return !isCovered && subtitles.hasFinished
    }

    private func batch(_ completion: @escaping (CastSubtitleBatch) -> Void) {
        queue.async { [self] in
            if let batch {
                completion(batch)
                return
            }
            waiting.append(completion)
            guard waiting.count == 1 else { return }
            subtitles.batch(around: startMs, patience: Self.patience) { [self] batch in
                queue.async { [self] in
                    self.batch = batch
                    let callbacks = waiting
                    waiting.removeAll()
                    callbacks.forEach { $0(batch) }
                }
            }
        }
    }
}
