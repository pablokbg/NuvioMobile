import Foundation

struct CastStart {
    enum Action: Equatable {
        case wait
        case seek(Int64)
        case finished
        case timedOut
    }

    static let timeout: TimeInterval = 45

    var positionMs: Int64
    var isLoaded = false
    private(set) var isPending = true
    let loadPositionMs: Int64
    private var seekTargetMs: Int64?
    private var isSeeking = false
    private var remainingSeeks = 3
    private var waitingSince: TimeInterval?

    init(positionMs: Int64, contentType: String) {
        let isAdaptive = ["application/x-mpegURL", "application/dash+xml"].contains(contentType)
        self.positionMs = positionMs
        loadPositionMs = isAdaptive ? positionMs : 0
        seekTargetMs = loadPositionMs
    }

    mutating func seekFinished(succeeded: Bool) {
        isSeeking = false
        if !succeeded { seekTargetMs = nil }
    }

    mutating func advance(isPlaying: Bool, isPaused: Bool, positionMs current: Int64, now: TimeInterval) -> Action {
        guard isPending else { return .finished }
        if isPaused {
            waitingSince = nil
            return .wait
        }
        let since = waitingSince ?? now
        waitingSince = since
        if now - since > Self.timeout { return .timedOut }
        guard isLoaded, isPlaying, !isSeeking, current > (seekTargetMs ?? 0) else { return .wait }
        guard seekTargetMs != positionMs, remainingSeeks > 0 else {
            isPending = false
            return .finished
        }
        remainingSeeks -= 1
        seekTargetMs = positionMs
        isSeeking = true
        waitingSince = nil
        return .seek(positionMs)
    }
}
