import Foundation

final class MatroskaSubtitleQueue {
    static let leadMs: Int64 = 30_000

    private let lock = NSLock()
    private var points: [MatroskaSubtitlePoint] = []
    private var focusMs: Int64

    init(startMs: Int64) { focusMs = startMs }

    func fill(_ points: [MatroskaSubtitlePoint]) { lock.withLock { self.points = points } }

    func focus(_ positionMs: Int64) { lock.withLock { focusMs = positionMs } }

    func next() -> MatroskaSubtitlePoint? {
        lock.withLock {
            guard !points.isEmpty else { return nil }
            return points.remove(at: points.firstIndex { $0.startMs >= focusMs - Self.leadMs } ?? 0)
        }
    }
}
