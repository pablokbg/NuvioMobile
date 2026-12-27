import Foundation

struct CastSubtitleChoice {
    let url: URL?
    let trackIndex: Int
    let language: String?
    let delayMs: Int64

    init?(url: String, trackIndex: Int32, language: String, delayMs: Int32) {
        self.url = URL(string: url)
        self.trackIndex = Int(trackIndex)
        self.language = CastLanguage.normalized(language)
        self.delayMs = Int64(delayMs)
        if self.url == nil, trackIndex < 0, self.language == nil { return nil }
    }
}

final class CastSubtitles {
    private struct Waiter {
        let startMs: Int64
        let endMs: Int64
        let completion: ([CastSubtitleCue]) -> Void
    }

    private struct BatchWaiter {
        let startMs: Int64
        let deadline: DispatchTime
        let completion: (CastSubtitleBatch) -> Void
    }

    private static let longestCueMs: Int64 = 15_000
    private static let shortestBatchMs: Int64 = 180_000

    let language: String
    private let choice: CastSubtitleChoice
    private let queue = DispatchQueue(label: "com.nuvio.cast.subtitles")
    private let reading: MatroskaSubtitleQueue
    private let onUnavailable: () -> Void
    private var cues: [CastSubtitleCue] = []
    private var pending: [Int64]?
    private var waiters: [Waiter] = []
    private var batchWaiters: [BatchWaiter] = []
    private var isFinished = false
    private var task: Task<Void, Never>?

    init(
        _ choice: CastSubtitleChoice,
        videoURL: String,
        headers: [String: String],
        startMs: Int64,
        onUnavailable: @escaping () -> Void
    ) {
        self.choice = choice
        language = choice.language ?? "und"
        self.onUnavailable = onUnavailable
        let reading = MatroskaSubtitleQueue(startMs: startMs - choice.delayMs)
        self.reading = reading
        task = Task { [weak self] in
            if let url = choice.url {
                let data = try? await Self.download(url)
                self?.finish(data.map(CastSubtitleParser.parse) ?? [])
            } else if let url = URL(string: videoURL) {
                await MatroskaSubtitleLoader(url: url, headers: headers).load(
                    choice,
                    queue: reading,
                    onIndexed: { self?.indexed($0) },
                    onCue: { self?.loaded($0, at: $1) }
                )
                self?.finish()
            } else {
                self?.finish()
            }
        }
    }

    deinit { task?.cancel() }

    func cancel() {
        task?.cancel()
        queue.async { [self] in
            isFinished = true
            let waiting = waiters
            waiters.removeAll()
            waiting.forEach { $0.completion([]) }
            answerBatches()
        }
    }

    var hasFinished: Bool { queue.sync { isFinished } }

    func batch(around startMs: Int64, patience: TimeInterval, _ completion: @escaping (CastSubtitleBatch) -> Void) {
        let deadline = DispatchTime.now() + patience
        queue.async { [self] in
            batchWaiters.append(BatchWaiter(startMs: startMs, deadline: deadline, completion: completion))
            answerBatches()
        }
        queue.asyncAfter(deadline: deadline) { [weak self] in self?.answerBatches() }
    }

    func overlapping(startMs: Int64, endMs: Int64, _ completion: @escaping ([CastSubtitleCue]) -> Void) {
        reading.focus(startMs - choice.delayMs)
        queue.async { [self] in
            waiters.append(Waiter(startMs: startMs, endMs: endMs, completion: completion))
            answer()
        }
    }

    private func indexed(_ times: [Int64]) {
        queue.async { [self] in pending = times.map { $0 + choice.delayMs } }
    }

    private func loaded(_ cue: CastSubtitleCue?, at time: Int64) {
        queue.async { [self] in
            if let cue = cue?.shifted(by: choice.delayMs) { cues.append(cue) }
            if let index = pending?.firstIndex(of: time + choice.delayMs) { pending?.remove(at: index) }
            answer()
        }
    }

    private func finish(_ loaded: [CastSubtitleCue] = []) {
        queue.async { [self] in
            guard !isFinished else { return }
            isFinished = true
            cues += loaded.compactMap { $0.shifted(by: choice.delayMs) }
            answer()
            if cues.isEmpty, task?.isCancelled != true { onUnavailable() }
        }
    }

    private func answerBatches() {
        guard !batchWaiters.isEmpty else { return }
        let sorted = cues.sorted { $0.startMs < $1.startMs }
        batchWaiters.removeAll { waiter in
            var covered = CastSubtitleBatch.everything
            if !isFinished {
                guard let pending, DispatchTime.now() >= waiter.deadline else { return false }
                covered = CastSubtitleBatch.covered(pending: pending, around: waiter.startMs)
                guard covered.upperBound - waiter.startMs >= Self.shortestBatchMs else { return false }
            }
            waiter.completion(CastSubtitleBatch(cues: sorted, covered: covered))
            return true
        }
    }

    private func answer() {
        answerBatches()
        let ready = waiters.filter(isReady)
        guard !ready.isEmpty else { return }
        waiters.removeAll(where: isReady)
        for waiter in ready {
            let matches = cues.filter { $0.startMs < waiter.endMs && $0.endMs > waiter.startMs }
            waiter.completion(matches.sorted { $0.startMs < $1.startMs })
        }
    }

    private func isReady(_ waiter: Waiter) -> Bool {
        if isFinished { return true }
        guard let pending else { return false }
        return !pending.contains { $0 < waiter.endMs && $0 > waiter.startMs - Self.longestCueMs }
    }

    private static func download(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
