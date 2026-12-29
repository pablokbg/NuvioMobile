import Foundation

struct DlnaClock {
    private static let longestStepMs: Int64 = 5_000
    private static let stepsToTrust = 2
    private static let freshness: TimeInterval = 3

    private var last: Int64?
    private var steps = 0
    private var movedAt: TimeInterval = 0
    private var changedAt: TimeInterval?

    mutating func observe(_ positionMs: Int64, at now: TimeInterval) {
        defer { last = positionMs }
        guard let last, positionMs != last else { return }
        if changedAt != nil { changedAt = now }
        guard positionMs > last, positionMs - last <= Self.longestStepMs else {
            steps = 0
            return
        }
        steps = now - movedAt < Self.freshness ? steps + 1 : 1
        movedAt = now
        if steps >= Self.stepsToTrust { changedAt = now }
    }

    func stillTime(at now: TimeInterval) -> TimeInterval { changedAt.map { now - $0 } ?? 0 }

    func isMoving(at now: TimeInterval) -> Bool {
        steps >= Self.stepsToTrust && now - movedAt < Self.freshness
    }
}
