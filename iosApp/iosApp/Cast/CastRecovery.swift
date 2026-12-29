import Foundation

struct CastRecovery {
    private static let limit = 3
    private static let longestGap: TimeInterval = 4
    private static let settling: TimeInterval = 5
    private static let gapMemory: TimeInterval = 60
    private static let steadyTime: TimeInterval = 60
    private static let longestAbsence: TimeInterval = 180
    static let longestOutage: TimeInterval = 420
    static let retryInterval: TimeInterval = 8
    static let contactMemory: TimeInterval = 12

    private var positionMs: Int64?
    private var attempts = 0
    private var steadyFor: TimeInterval = 0
    private var lastSeen: TimeInterval?
    private var gapEnded: TimeInterval?
    private var gapLength: TimeInterval = 0
    private var outageStart: TimeInterval?
    private var waitedUntil: TimeInterval?
    private var hasReachedReceiver = false
    private var expectsReceiver = false

    static var now: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    mutating func observe(positionMs current: Int64, isPlaying: Bool, now: TimeInterval = CastRecovery.now) {
        let elapsed = see(now)
        guard isPlaying, current > 0 else { return }
        hasReachedReceiver = true
        if let gapEnded, now - gapEnded < Self.settling { return }
        outageStart = nil
        waitedUntil = nil
        positionMs = current
        steadyFor += elapsed
        if steadyFor >= Self.steadyTime { attempts = 0 }
    }

    mutating func startAgain() {
        let expectsReceiver = expectsReceiver || hasReachedReceiver
        self = CastRecovery()
        self.expectsReceiver = expectsReceiver
    }

    private mutating func see(_ now: TimeInterval) -> TimeInterval {
        let elapsed = now - (lastSeen ?? now)
        lastSeen = now
        if elapsed > Self.longestGap {
            gapEnded = now
            gapLength = elapsed
        }
        return elapsed
    }

    mutating func waitForReceiver(now: TimeInterval = CastRecovery.now) {
        if outageStart == nil { outageStart = now }
        if let waitedUntil, now - waitedUntil > Self.longestAbsence { outageStart = -.infinity }
        waitedUntil = now
        _ = see(now)
    }

    func canKeepWaiting(now: TimeInterval = CastRecovery.now) -> Bool {
        guard let outageStart else { return expectsReceiver }
        return now - outageStart < Self.longestOutage && now - (waitedUntil ?? now) < Self.longestAbsence
    }

    func wasInterrupted(now: TimeInterval = CastRecovery.now) -> Bool {
        guard let lastSeen else { return false }
        return outageStart != nil || now - lastSeen > Self.longestGap || gapEnded.map { now - $0 < Self.gapMemory } == true
    }

    private func absence(now: TimeInterval) -> TimeInterval {
        guard let lastSeen else { return 0 }
        return max(now - lastSeen, gapEnded.map { now - $0 < Self.gapMemory } == true ? gapLength : 0)
    }

    mutating func paused() { positionMs = nil }

    mutating func moved(to target: Int64) {
        if positionMs != nil { positionMs = target }
    }

    mutating func resumePosition(now: TimeInterval = CastRecovery.now) -> Int64? {
        guard let positionMs, absence(now: now) < Self.longestAbsence, attempts < (wasInterrupted(now: now) ? Self.limit : 1) else { return nil }
        attempts += 1
        steadyFor = 0
        lastSeen = nil
        gapEnded = nil
        self.positionMs = nil
        if outageStart == nil { outageStart = now }
        waitedUntil = now
        return positionMs
    }
}
