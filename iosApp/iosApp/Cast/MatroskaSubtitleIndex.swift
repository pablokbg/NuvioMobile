import Compression
import Foundation

struct MatroskaSubtitleTrack: Equatable {
    enum Compression: Equatable {
        case none
        case zlib
        case header([UInt8])
        case unsupported
    }

    let number: UInt64
    let codec: String
    let language: String
    let isForced: Bool
    let compression: Compression

    var isText: Bool { codec.hasPrefix("S_TEXT/") || codec == "S_ASS" || codec == "S_SSA" }
}

struct MatroskaSubtitlePoint: Equatable {
    let startMs: Int64
    let durationMs: Int64?
    let cluster: Int64
    let offset: Int64
}

enum MatroskaSubtitleIndex {
    struct Header {
        let tracks: [MatroskaSubtitleTrack]
        let cuesPosition: Int64
        let segmentStart: Int64
        let timescale: Double
    }

    static let largestClusterHeader = 12

    static func header(_ bytes: [UInt8]) -> Header? {
        guard let file = EBMLElement.read(bytes, at: 0, limit: bytes.count), file.id == 0x1A45_DFA3,
              let segment = EBMLElement.read(bytes, at: file.end, limit: bytes.count), segment.id == 0x1853_8067
        else { return nil }
        var tracks: [MatroskaSubtitleTrack]?
        var cues: Int64?
        var timescale = 1_000_000.0
        for element in segment.children(bytes) {
            if element.id == 0x1F43_B675 { break }
            if element.isTruncated { continue }
            switch element.id {
            case 0x114D_9B74: cues = cues ?? position(ofCuesIn: element, bytes)
            case 0x1549_A966:
                timescale = child(element, 0x2A_D7B1, bytes)?.unsigned(bytes).map { Double($0) } ?? timescale
            case 0x1654_AE6B:
                tracks = element.children(bytes).filter { $0.id == 0xAE }.compactMap { track($0, bytes) }
            default: break
            }
        }
        guard let tracks, let cues else { return nil }
        let start = Int64(segment.start)
        return Header(tracks: tracks, cuesPosition: start + cues, segmentStart: start, timescale: timescale)
    }

    private static let largestPosition: UInt64 = 1 << 50

    static func points(_ bytes: [UInt8], track: UInt64, header: Header) -> [MatroskaSubtitlePoint] {
        guard let cues = EBMLElement.read(bytes, at: 0, limit: bytes.count), cues.id == 0x1C53_BB6B else { return [] }
        return cues.children(bytes).filter { $0.id == 0xBB }.flatMap { point -> [MatroskaSubtitlePoint] in
            let fields = point.children(bytes)
            guard let time = fields.first(where: { $0.id == 0xB3 })?.unsigned(bytes) else { return [] }
            return fields.filter { $0.id == 0xB7 }.compactMap { position in
                guard child(position, 0xF7, bytes)?.unsigned(bytes) == track,
                      let cluster = child(position, 0xF1, bytes)?.unsigned(bytes),
                      let offset = child(position, 0xF0, bytes)?.unsigned(bytes),
                      max(cluster, offset) < largestPosition else { return nil }
                return MatroskaSubtitlePoint(
                    startMs: milliseconds(time, header.timescale),
                    durationMs: child(position, 0xB2, bytes)?.unsigned(bytes).map { milliseconds($0, header.timescale) },
                    cluster: header.segmentStart + Int64(cluster),
                    offset: Int64(offset)
                )
            }
        }.sorted { $0.startMs < $1.startMs }
    }

    static func cue(
        _ bytes: [UInt8],
        point: MatroskaSubtitlePoint,
        track: MatroskaSubtitleTrack,
        timescale: Double
    ) -> CastSubtitleCue? {
        for start in 5...largestClusterHeader {
            guard let element = EBMLElement.read(bytes, at: start, limit: bytes.count), !element.isTruncated,
                  element.id == 0xA0 || element.id == 0xA3 else { continue }
            let block = element.id == 0xA3 ? element : child(element, 0xA1, bytes)
            guard let block, let number = EBMLElement.number(bytes, at: block.start, limit: block.end, keepsMarker: false),
                  number.value == track.number, block.start + number.length + 3 <= block.end else { continue }
            let payload = Array(bytes[(block.start + number.length + 3)..<block.end])
            guard let data = expand(payload, track.compression) else { return nil }
            let length = (element.id == 0xA0 ? child(element, 0x9B, bytes)?.unsigned(bytes) : nil)
                .map { milliseconds($0, timescale) } ?? point.durationMs ?? 4_000
            let text = text(data, codec: track.codec)
            guard !text.isEmpty, length > 0 else { return nil }
            return CastSubtitleCue(startMs: point.startMs, endMs: point.startMs + length, text: text)
        }
        return nil
    }

    static func choose(_ tracks: [MatroskaSubtitleTrack], index: Int, language: String?) -> MatroskaSubtitleTrack? {
        if index >= 0 { return tracks.indices.contains(index) && tracks[index].isText ? tracks[index] : nil }
        guard let wanted = CastLanguage.normalized(language) else { return nil }
        let matches = tracks.filter { $0.isText && CastLanguage.normalized($0.language) == wanted }
        return matches.first { !$0.isForced } ?? matches.first
    }

    private static func text(_ data: [UInt8], codec: String) -> String {
        let value = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        return codec.hasSuffix("ASS") || codec.hasSuffix("SSA")
            ? CastSubtitleParser.assText(value, skipping: 8)
            : CastSubtitleParser.plainText(value)
    }

    private static func expand(_ payload: [UInt8], _ compression: MatroskaSubtitleTrack.Compression) -> [UInt8]? {
        switch compression {
        case .none: return payload
        case .header(let prefix): return prefix + payload
        case .unsupported: return nil
        case .zlib:
            guard payload.count > 6 else { return nil }
            var output = [UInt8](repeating: 0, count: 65_536)
            let count = payload.withUnsafeBufferPointer { source in
                compression_decode_buffer(
                    &output, output.count, source.baseAddress! + 2, source.count - 2, nil, COMPRESSION_ZLIB
                )
            }
            return count > 0 ? Array(output.prefix(count)) : nil
        }
    }

    private static func track(_ entry: EBMLElement, _ bytes: [UInt8]) -> MatroskaSubtitleTrack? {
        guard child(entry, 0x83, bytes)?.unsigned(bytes) == 17,
              let number = child(entry, 0xD7, bytes)?.unsigned(bytes) else { return nil }
        let language = child(entry, 0x22_B59D, bytes) ?? child(entry, 0x22_B59C, bytes)
        return MatroskaSubtitleTrack(
            number: number,
            codec: child(entry, 0x86, bytes)?.string(bytes) ?? "",
            language: language?.string(bytes) ?? "eng",
            isForced: child(entry, 0x55AA, bytes)?.unsigned(bytes) == 1,
            compression: compression(entry, bytes)
        )
    }

    private static func compression(_ entry: EBMLElement, _ bytes: [UInt8]) -> MatroskaSubtitleTrack.Compression {
        guard let list = child(entry, 0x6D80, bytes) else { return .none }
        let encodings = list.children(bytes).filter { $0.id == 0x6240 }
        guard encodings.count == 1, let settings = child(encodings[0], 0x5034, bytes) else { return .unsupported }
        switch child(settings, 0x4254, bytes)?.unsigned(bytes) ?? 0 {
        case 0: return .zlib
        case 3: return .header(child(settings, 0x4255, bytes).map { Array(bytes[$0.start..<$0.end]) } ?? [])
        default: return .unsupported
        }
    }

    private static func position(ofCuesIn seekHead: EBMLElement, _ bytes: [UInt8]) -> Int64? {
        seekHead.children(bytes).first { child($0, 0x53AB, bytes)?.unsigned(bytes) == 0x1C53_BB6B }
            .flatMap { child($0, 0x53AC, bytes)?.unsigned(bytes) }.flatMap { $0 < largestPosition ? Int64($0) : nil }
    }

    private static func child(_ element: EBMLElement, _ id: UInt32, _ bytes: [UInt8]) -> EBMLElement? {
        element.children(bytes).first { $0.id == id }
    }

    private static func milliseconds(_ ticks: UInt64, _ timescale: Double) -> Int64 {
        let value = (Double(ticks) * timescale / 1_000_000).rounded()
        return value.isFinite ? Int64(min(value, 1e12)) : 0
    }
}
