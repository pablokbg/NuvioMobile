import Foundation

enum AdvancedSubtitleWriter {
    private static let height = 1080
    private static let sizePerPoint = 4.5
    private static let boxPadding = 6
    private static let outlineWidth = 3

    static func text(_ cues: [CastSubtitleCue], style: CastSubtitleStyle) -> String {
        header(style) + cues.map { cue in
            "Dialogue: 0,\(stamp(cue.startMs)),\(stamp(cue.endMs)),Default,,0,0,0,,\(escaped(cue.text))\r\n"
        }.joined()
    }

    private static func header(_ style: CastSubtitleStyle) -> String {
        let hasBox = style.background.isVisible
        let border = hasBox ? style.background : style.outline
        let width = hasBox ? boxPadding : (style.outline.isVisible ? outlineWidth : 0)
        let fields = [
            "Default", "Arial", "\(Int((Double(style.size) * sizePerPoint).rounded()))",
            style.text.ass, style.text.ass, border.ass, hasBox ? border.ass : CastColor(argb: 0).ass,
            style.isBold ? "-1" : "0", "0", "0", "0", "100", "100", "0", "0",
            hasBox ? "3" : "1", "\(width)", "0", "2", "60", "60", "\(margin(style))", "1",
        ]
        return [
            "[Script Info]",
            "ScriptType: v4.00+",
            "PlayResX: 1920",
            "PlayResY: \(height)",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, "
                + "Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, "
                + "BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: " + fields.joined(separator: ","),
            "",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
            "",
        ].joined(separator: "\r\n")
    }

    private static func margin(_ style: CastSubtitleStyle) -> Int {
        min(max(style.bottomOffset * height / 200, 20), height * 3 / 4)
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "/")
            .replacingOccurrences(of: "{", with: "(")
            .replacingOccurrences(of: "}", with: ")")
            .replacingOccurrences(of: "\n", with: "\\N")
    }

    private static func stamp(_ milliseconds: Int64) -> String {
        let hundredths = milliseconds / 10
        return String(
            format: "%lld:%02lld:%02lld.%02lld",
            hundredths / 360_000, hundredths / 6_000 % 60, hundredths / 100 % 60, hundredths % 100
        )
    }
}
