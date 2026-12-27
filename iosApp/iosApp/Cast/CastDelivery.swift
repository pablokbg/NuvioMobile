import Foundation

struct CastDelivery {
    private static let minimumWait: TimeInterval = 8
    private static let window = 4

    private var transfers: [(media: TimeInterval, wait: TimeInterval)] = []

    var isTooSlow: Bool {
        let media = transfers.reduce(0) { $0 + $1.media }
        let wait = transfers.reduce(0) { $0 + $1.wait }
        return transfers.count > 1 && wait >= Self.minimumWait && wait > media
    }

    mutating func finished(media: TimeInterval, wait: TimeInterval) {
        transfers.append((media, wait))
        if transfers.count > Self.window { transfers.removeFirst() }
    }
}

struct CastStall {
    static let slowLimit: TimeInterval = 10
    static let limit: TimeInterval = 25
    private static let window: TimeInterval = 90

    private var waits: [(at: TimeInterval, length: TimeInterval)] = []
    private var last: TimeInterval?

    mutating func reset() {
        waits = []
        last = nil
    }

    mutating func advance(isBuffering: Bool, isSlow: Bool = false, now: TimeInterval) -> Bool {
        waits.removeAll { now - $0.at > Self.window }
        guard isBuffering else {
            last = nil
            return false
        }
        if let last { waits.append((now, min(5, now - last))) }
        last = now
        return waits.reduce(0) { $0 + $1.length } >= (isSlow ? Self.slowLimit : Self.limit)
    }
}
