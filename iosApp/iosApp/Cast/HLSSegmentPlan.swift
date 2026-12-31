import Foundation

struct HLSSegmentPlan: Equatable {
    static let timescale: Int64 = 90_000
    private static let shortestLength = timescale
    private static let usualLength = 4 * timescale
    private static let segmentBits: Int64 = 100_000_000
    private static let heavyBytes: Int64 = 8_000_000
    private static let partBytes: Int64 = 4_000_000
    private static let maximumLength = 60 * timescale
    private static let startMarginMs: Int64 = 200
    private static let maximumRewindMs: Int64 = 12_000

    let starts: [Int64]
    let end: Int64
    private let independent: [Bool]

    init?(keyframes: [Int64], offsets: [Int64] = [], end: Int64, bandwidth: Int64 = 1) {
        let affordable = Self.segmentBits * Self.timescale / max(1, bandwidth)
        let minimumLength = min(Self.usualLength, max(Self.shortestLength, affordable))
        let hasOffsets = offsets.count == keyframes.count
        let points = keyframes.enumerated().sorted { $0.element < $1.element }.filter { $0.element < end }
        var groups: [(start: Int64, offset: Int64, longestGap: Int64)] = []
        for (position, point) in points.enumerated() {
            let next = position + 1 < points.count ? points[position + 1] : nil
            let gap = (next?.element ?? end) - point.element
            let bytes = hasOffsets ? next.map { offsets[$0.offset] - offsets[point.offset] } : nil
            let isHeavy = gap >= Self.usualLength && (bytes ?? bandwidth * gap / Self.timescale / 8) > Self.heavyBytes
            let length = groups.last.map { point.element - $0.start } ?? minimumLength
            if length >= minimumLength || (isHeavy && length >= Self.shortestLength) {
                groups.append((point.element, hasOffsets ? offsets[point.offset] : 0, gap))
            } else {
                groups[groups.count - 1].longestGap = max(groups[groups.count - 1].longestGap, gap)
            }
        }
        guard !groups.isEmpty else { return nil }
        var starts: [Int64] = []
        var independent: [Bool] = []
        for (index, group) in groups.enumerated() {
            let next = index + 1 < groups.count ? groups[index + 1] : nil
            let length = (next?.start ?? end) - group.start
            guard length > 0, length <= Self.maximumLength else { return nil }
            let bytes = hasOffsets ? next.map { $0.offset - group.offset } : nil
            let parts = group.longestGap >= Self.usualLength
                ? Self.parts(bytes ?? bandwidth * length / Self.timescale / 8, length) : 1
            for part in 0..<parts {
                starts.append(group.start + length * part / parts)
                independent.append(part == 0)
            }
        }
        self.starts = starts
        self.independent = independent
        self.end = end
    }

    private static func parts(_ bytes: Int64, _ length: Int64) -> Int64 {
        guard bytes > heavyBytes else { return 1 }
        return max(1, min((bytes + partBytes - 1) / partBytes, length / shortestLength))
    }

    var count: Int { starts.count }

    var isIndependent: Bool { !independent.contains(false) }

    func isIndependent(_ index: Int) -> Bool { !independent.indices.contains(index) || independent[index] }

    func keyframe(before index: Int) -> Int { independent[...index].lastIndex(of: true) ?? 0 }

    func end(of index: Int) -> Int64 { index + 1 < starts.count ? starts[index + 1] : end }

    func length(_ index: Int) -> Int64 { end(of: index) - starts[index] }

    var mediaPlaylist: String { playlist(map: "init.mp4", suffix: "m4s") }

    func subtitlePlaylist(slot: Int) -> String { playlist(map: nil, prefix: "\(slot)-", suffix: "vtt") }

    func index(atMs positionMs: Int64) -> Int {
        let time = max(0, positionMs) * Self.timescale / 1000
        return max(0, (starts.firstIndex { $0 > time } ?? count) - 1)
    }

    func startMs(near positionMs: Int64) -> Int64 {
        guard positionMs > 0 else { return 0 }
        let start = milliseconds(of: keyframe(before: index(atMs: positionMs))).start + Self.startMarginMs
        return positionMs - start > Self.maximumRewindMs ? positionMs : start
    }

    func nextStartMs(after positionMs: Int64) -> Int64? {
        let current = index(atMs: positionMs)
        guard let next = (current + 1..<max(count, current + 1)).first(where: { independent[$0] }) else { return nil }
        return milliseconds(of: next).start + Self.startMarginMs
    }

    func milliseconds(of index: Int) -> (start: Int64, end: Int64) {
        (starts[index] * 1000 / Self.timescale, end(of: index) * 1000 / Self.timescale)
    }

    private func playlist(map: String?, prefix: String = "", suffix: String) -> String {
        let seconds = (0..<count).map { Double(length($0)) / Double(Self.timescale) }
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(Int((seconds.max() ?? 0).rounded(.up)))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
        ]
        if isIndependent { lines.append("#EXT-X-INDEPENDENT-SEGMENTS") }
        if let map { lines.append("#EXT-X-MAP:URI=\"\(map)\"") }
        for (index, length) in seconds.enumerated() {
            lines.append(String(format: "#EXTINF:%.5f,", locale: Locale(identifier: "en_US_POSIX"), length))
            lines.append("\(prefix)\(index).\(suffix)")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}
