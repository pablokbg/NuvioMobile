import Foundation

struct CastSubtitleCue: Equatable {
    let startMs: Int64
    let endMs: Int64
    let text: String

    func shifted(by delayMs: Int64) -> CastSubtitleCue? {
        guard endMs + delayMs > 0 else { return nil }
        return CastSubtitleCue(startMs: max(0, startMs + delayMs), endMs: endMs + delayMs, text: text)
    }
}

enum CastSubtitleFormat {
    static func srt(_ cues: [CastSubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            let span = "\(stamp(cue.startMs, ",")) --> \(stamp(cue.endMs, ","))"
            return "\(index + 1)\r\n\(span)\r\n\(cue.text.replacingOccurrences(of: "\n", with: "\r\n"))\r\n\r\n"
        }.joined()
    }

    static func webVTT(_ cues: [CastSubtitleCue], style: CastSubtitleStyle = .standard) -> String {
        let rules = style == .standard ? "" : "STYLE\n::cue { \(style.css) }\n\n"
        return "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n\n" + rules + cues.map { cue in
            "\(stamp(cue.startMs, ".")) --> \(stamp(cue.endMs, "."))\n\(escaped(cue.text))\n\n"
        }.joined()
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func stamp(_ milliseconds: Int64, _ separator: String) -> String {
        let seconds = milliseconds / 1000
        return String(
            format: "%02lld:%02lld:%02lld%@%03lld",
            seconds / 3600, seconds / 60 % 60, seconds % 60, separator, milliseconds % 1000
        )
    }
}
