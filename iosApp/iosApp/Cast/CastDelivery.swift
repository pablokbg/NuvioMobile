import Foundation

struct CastDelivery {
    private struct Transfer {
        let media: TimeInterval
        let bytes: Int
        let start: TimeInterval
    }

    private static let minimumWait: TimeInterval = 8
    private static let minimumSending: TimeInterval = 5
    private static let warmUpSending: TimeInterval = 8
    private static let warmUpTransfers = 2
    private static let minimumBytes = 1_000_000
    private static let window = 4

    private var transfers: [(media: TimeInterval, wait: TimeInterval)] = []
    private var speeds: [(bytes: Int, time: TimeInterval)] = []
    private var ongoing: [Int: Transfer] = [:]
    private var lastID = 0

    func isTooSlow(now: TimeInterval) -> Bool {
        let media = transfers.reduce(0) { $0 + $1.media }
        let wait = transfers.reduce(0) { $0 + $1.wait }
        let isWarmingUp = transfers.count <= Self.warmUpTransfers
        if transfers.count > 1, wait >= Self.minimumWait, wait > (isWarmingUp ? 2 : 1) * media,
           let last = transfers.last, last.wait > last.media {
            return true
        }
        let shortest = isWarmingUp ? Self.warmUpSending : Self.minimumSending
        return ongoing.values.contains { now - $0.start > max(shortest, (isWarmingUp ? 3 : 2) * $0.media) }
    }

    func bitsPerSecond(now: TimeInterval) -> Int64 {
        let pending = ongoing.values.filter { $0.bytes >= Self.minimumBytes && now - $0.start > Self.minimumSending }
        let bytes = speeds.reduce(0) { $0 + $1.bytes } + pending.reduce(0) { $0 + $1.bytes }
        let time = speeds.reduce(0) { $0 + $1.time } + pending.reduce(0) { $0 + now - $1.start }
        return time > 0 ? Int64(Double(bytes) * 8 / time) : 0
    }

    mutating func started(media: TimeInterval, bytes: Int, now: TimeInterval) -> Int {
        lastID += 1
        ongoing[lastID] = Transfer(media: media, bytes: bytes, start: now)
        return lastID
    }

    mutating func dropped(_ id: Int) { ongoing[id] = nil }

    mutating func finished(_ id: Int, requested: TimeInterval, now: TimeInterval) {
        guard let transfer = ongoing.removeValue(forKey: id) else { return }
        transfers.append((transfer.media, now - requested))
        if transfers.count > Self.window { transfers.removeFirst() }
        guard transfer.bytes >= Self.minimumBytes else { return }
        speeds.append((transfer.bytes, max(now - transfer.start, 0.001)))
        if speeds.count > Self.window { speeds.removeFirst() }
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
