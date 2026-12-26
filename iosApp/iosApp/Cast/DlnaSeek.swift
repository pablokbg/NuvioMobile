import Foundation

struct DlnaSeek {
    private static let toleranceMs: Int64 = 15_000
    private static let retryDelay: TimeInterval = 1
    private static let landingTime: TimeInterval = 4
    private static let patience: TimeInterval = 30
    private static let maximumAccepted = 3

    let positionMs: Int64
    private var deadline: TimeInterval?
    private var nextAttempt: TimeInterval = 0
    private var accepted = 0

    init(positionMs: Int64) {
        self.positionMs = positionMs
    }

    func isDue(at now: TimeInterval) -> Bool { now >= nextAttempt }

    mutating func attempted(at now: TimeInterval) {
        if deadline == nil { deadline = now + Self.patience }
    }

    mutating func answered(accepted isAccepted: Bool, at now: TimeInterval) {
        if isAccepted { accepted += 1 }
        nextAttempt = now + (isAccepted ? Self.landingTime : Self.retryDelay)
    }

    func hasLanded(at reportedMs: Int64?) -> Bool {
        guard accepted > 0 else { return false }
        guard let reportedMs else { return true }
        return abs(reportedMs - positionMs) <= Self.toleranceMs
    }

    func isHopeless(at now: TimeInterval) -> Bool {
        guard isDue(at: now) else { return false }
        return accepted >= Self.maximumAccepted || deadline.map { now > $0 } ?? false
    }
}
