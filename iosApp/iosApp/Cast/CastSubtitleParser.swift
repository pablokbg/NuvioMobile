import Foundation

enum CastSubtitleParser {
    static func parse(_ data: Data) -> [CastSubtitleCue] {
        let text = decode(data)
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let cues = text.contains("\nDialogue:") ? parseASS(text) : parseBlocks(text)
        return cues.sorted { $0.startMs < $1.startMs }
    }

    static func plainText(_ value: String) -> String {
        let withoutOverrides = value
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"</?[A-Za-z][^>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\[Nn]"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\\h", with: " ")
        return [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")]
            .reduce(withoutOverrides) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func assText(_ fields: String, skipping count: Int) -> String {
        let parts = fields.split(separator: ",", maxSplits: count, omittingEmptySubsequences: false)
        guard parts.count > count else { return "" }
        let isDrawing = parts[count].range(of: #"\{[^}]*\\p[1-9]"#, options: .regularExpression) != nil
        return isDrawing ? "" : plainText(String(parts[count]))
    }

    private static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        var converted: NSString?
        let encoding = NSString.stringEncoding(for: data, convertedString: &converted, usedLossyConversion: nil)
        if encoding != 0, let converted { return converted as String }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    private static func parseBlocks(_ text: String) -> [CastSubtitleCue] {
        let lines = text.components(separatedBy: "\n")
        var cues: [CastSubtitleCue] = []
        var index = 0
        while index < lines.count {
            guard let span = span(lines[index]) else {
                index += 1
                continue
            }
            index += 1
            var content: [String] = []
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                content.append(lines[index])
                index += 1
            }
            append(span.start, span.end, plainText(content.joined(separator: "\n")), to: &cues)
        }
        return cues
    }

    private static func parseASS(_ text: String) -> [CastSubtitleCue] {
        var cues: [CastSubtitleCue] = []
        for line in text.components(separatedBy: "\n") where line.hasPrefix("Dialogue:") {
            let fields = line.dropFirst("Dialogue:".count)
            let parts = fields.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let start = milliseconds(parts[1]), let end = milliseconds(parts[2]) else { continue }
            append(start, end, assText(String(fields), skipping: 9), to: &cues)
        }
        return cues
    }

    private static func append(_ start: Int64, _ end: Int64, _ text: String, to cues: inout [CastSubtitleCue]) {
        if end > start, !text.isEmpty { cues.append(CastSubtitleCue(startMs: start, endMs: end, text: text)) }
    }

    private static func span(_ line: String) -> (start: Int64, end: Int64)? {
        guard let arrow = line.range(of: "-->"),
              let end = line[arrow.upperBound...].split(separator: " ").first,
              let first = milliseconds(line[..<arrow.lowerBound]), let last = milliseconds(end) else { return nil }
        return (first, last)
    }

    private static func milliseconds(_ value: Substring) -> Int64? {
        let parts = value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count),
              let seconds = Double(parts[parts.count - 1]), (0..<100_000).contains(seconds),
              let minutes = Int64(parts[parts.count - 2]), (0..<100_000).contains(minutes),
              let hours = parts.count == 3 ? Int64(parts[0]) : 0, (0..<10_000).contains(hours) else { return nil }
        return (hours * 60 + minutes) * 60_000 + Int64((seconds * 1000).rounded())
    }
}
