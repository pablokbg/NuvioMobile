import Foundation

struct HLSSegmentPlan: Equatable {
    static let timescale: Int64 = 90_000
    private static let shortestLength = timescale
    private static let usualLength = 4 * timescale
    private static let segmentBits: Int64 = 100_000_000
    private static let maximumLength = 60 * timescale
    private static let startMarginMs: Int64 = 200
    private static let maximumRewindMs: Int64 = 12_000

    let starts: [Int64]
    let end: Int64

    init?(keyframes: [Int64], end: Int64, bandwidth: Int64 = 1) {
        let affordable = Self.segmentBits * Self.timescale / max(1, bandwidth)
        let minimumLength = min(Self.usualLength, max(Self.shortestLength, affordable))
        var starts: [Int64] = []
        for time in keyframes.sorted() where time < end {
            guard let last = starts.last else {
                starts.append(time)
                continue
            }
            if time - last >= minimumLength { starts.append(time) }
        }
        guard !starts.isEmpty else { return nil }
        self.starts = starts
        self.end = end
        guard (0..<starts.count).allSatisfy({ length($0) > 0 && length($0) <= Self.maximumLength }) else { return nil }
    }

    var count: Int { starts.count }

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
        let start = milliseconds(of: index(atMs: positionMs)).start + Self.startMarginMs
        return positionMs - start > Self.maximumRewindMs ? positionMs : start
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
            "#EXT-X-INDEPENDENT-SEGMENTS",
        ]
        if let map { lines.append("#EXT-X-MAP:URI=\"\(map)\"") }
        for (index, length) in seconds.enumerated() {
            lines.append(String(format: "#EXTINF:%.5f,", locale: Locale(identifier: "en_US_POSIX"), length))
            lines.append("\(prefix)\(index).\(suffix)")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}
