import Foundation
import Libavcodec
import Libavformat
import Libavutil

enum CastRemuxError: Error {
    case unsupported
    case unplayableVideo
    case failed
}

struct CastAudioChoice {
    let index: Int
    let language: String?
}

struct CastAudioSupport {
    let codecs: Set<UInt32>

    static let standard = CastAudioSupport(codecs: Set([
        AV_CODEC_ID_AAC, AV_CODEC_ID_MP3, AV_CODEC_ID_OPUS, AV_CODEC_ID_VORBIS, AV_CODEC_ID_FLAC,
    ].map(\.rawValue)))
    static let television = CastAudioSupport(
        codecs: standard.codecs.union([AV_CODEC_ID_AC3, AV_CODEC_ID_EAC3].map(\.rawValue))
    )
}

final class CastRemuxer {
    private final class Interruption {
        private let lock = NSLock()
        private var value = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func cancel() {
            lock.lock()
            value = true
            lock.unlock()
        }
    }

    private static let receiverVideo: Set<UInt32> = Set([
        AV_CODEC_ID_H264, AV_CODEC_ID_HEVC, AV_CODEC_ID_VP8, AV_CODEC_ID_VP9, AV_CODEC_ID_AV1, AV_CODEC_ID_NONE,
    ].map(\.rawValue))
    private static let maximumAudioLag = 10 * HLSSegmentPlan.timescale
    private static let boundaryTolerance: Int64 = 450

    let plan: HLSSegmentPlan
    let initialization: Data
    let masterPlaylist: String
    private let url: String
    private let headers: [String: String]
    private let interruption: Interruption
    private var context: UnsafeMutablePointer<AVFormatContext>?
    private var packet: UnsafeMutablePointer<AVPacket>?
    private let videoIndex: Int32
    private let audioIndex: Int32
    private let videoOrigin: Int64
    private let audio: CastAudioConverter
    private var video: [FragmentedMP4.VideoSample] = []
    private var nextSegment: Int?
    private var isWaitingForKeyframe = true
    private var hasEnded = false
    private var waitingStart: Int64 = 0
    private var reordering: FragmentedMP4.Reordering?

    static func open(
        url: String,
        headers: [String: String],
        audio choice: CastAudioChoice,
        support: CastAudioSupport = .standard,
        always: Bool = false,
        onCreate: (@escaping () -> Void, @escaping () -> Bool) -> Void = { _, _ in }
    ) throws -> CastRemuxer? {
        let interruption = Interruption()
        onCreate({ interruption.cancel() }, { interruption.isCancelled })
        var context = try openInput(url: url, headers: headers, interruption: interruption)
        var isHandedOver = false
        defer { if !isHandedOver { avformat_close_input(&context) } }
        guard let input = context else { throw CastRemuxError.failed }
        let streams = (0..<Int(input.pointee.nb_streams)).compactMap { input.pointee.streams[$0] }
        let pictures = streams.filter(isPicture)
        guard pictures.isEmpty || pictures.contains(where: { canPlay($0.pointee.codecpar.pointee.codec_id) }) else {
            throw CastRemuxError.unplayableVideo
        }
        let audioStreams = streams.filter { $0.pointee.codecpar.pointee.codec_type == AVMEDIA_TYPE_AUDIO }
        guard let selected = chooseAudio(audioStreams, choice) else { return nil }
        let isPlayable = support.codecs.contains(selected.pointee.codecpar.pointee.codec_id.rawValue)
        if !always, isPlayable, selected == audioStreams.first { return nil }
        guard let picture = streams.first(where: isVideo) else { throw CastRemuxError.unsupported }
        isHandedOver = true
        return try CastRemuxer(input, url: url, headers: headers, video: picture, audio: selected, interruption: interruption)
    }

    private init(
        _ input: UnsafeMutablePointer<AVFormatContext>,
        url: String,
        headers: [String: String],
        video: UnsafeMutablePointer<AVStream>,
        audio: UnsafeMutablePointer<AVStream>,
        interruption: Interruption
    ) throws {
        var context: UnsafeMutablePointer<AVFormatContext>? = input
        do {
            Self.keep([video.pointee.index, audio.pointee.index], in: input)
            guard av_seek_frame(input, video.pointee.index, 0, AVSEEK_FLAG_BACKWARD) >= 0 else {
                throw CastRemuxError.unsupported
            }
            let keyframes = Self.keyframes(video)
            guard let origin = keyframes.first?.time else { throw CastRemuxError.unsupported }
            let base = video.pointee.time_base
            let length = Self.duration(input, video)
            guard length > 0,
                  let plan = HLSSegmentPlan(
                      keyframes: keyframes.map { Self.ticks($0.time - origin, base) },
                      offsets: keyframes.map(\.offset),
                      end: length,
                      bandwidth: Self.bandwidth(input, length)
                  )
            else { throw CastRemuxError.unsupported }
            let converter = try CastAudioConverter(parameters: audio.pointee.codecpar)
            initialization = try CastInitialization.data(video: video.pointee.codecpar, audio: converter)
            masterPlaylist = try CastInitialization.masterPlaylist(
                video: video.pointee.codecpar,
                frameRate: video.pointee.avg_frame_rate,
                bandwidth: Self.bandwidth(input, length)
            )
            self.plan = plan
            self.audio = converter
            videoIndex = video.pointee.index
            audioIndex = audio.pointee.index
            videoOrigin = Self.ticks(origin, base)
        } catch {
            avformat_close_input(&context)
            throw error
        }
        self.context = context
        self.url = url
        self.headers = headers
        self.interruption = interruption
        packet = av_packet_alloc()
    }

    deinit {
        av_packet_free(&packet)
        avformat_close_input(&context)
    }

    var isCancelled: Bool { interruption.isCancelled }

    func cancel() { interruption.cancel() }

    func reopen() {
        guard !isCancelled, let current = context else { return }
        var replacement = try? Self.openInput(url: url, headers: headers, interruption: interruption)
        guard let input = replacement, input.pointee.nb_streams == current.pointee.nb_streams else {
            avformat_close_input(&replacement)
            return
        }
        Self.keep([videoIndex, audioIndex], in: input)
        avformat_close_input(&context)
        context = input
        nextSegment = nil
    }

    private static func keep(_ indices: Set<Int32>, in input: UnsafeMutablePointer<AVFormatContext>) {
        for index in 0..<Int(input.pointee.nb_streams) where !indices.contains(Int32(index)) {
            input.pointee.streams[index]?.pointee.discard = AVDISCARD_ALL
        }
    }

    func segment(_ index: Int, fromKeyframe: Bool = false) throws -> Data {
        guard index >= 0, index < plan.count else { throw CastRemuxError.failed }
        if fromKeyframe || nextSegment != index { try seek(to: plan.keyframe(before: index)) }
        let end = plan.end(of: index)
        let isLast = index == plan.count - 1
        let needsKeyframe = plan.isIndependent(index + 1)
        var cut = isLast ? nil : cutIndex(end, needsKeyframe)
        while !hasEnded, cut == nil || !audio.covers(end) {
            let countBefore = video.count
            try readPacket()
            if !isLast, cut == nil, video.count > countBefore { cut = cutIndex(end, needsKeyframe) }
            if let last = video.last, last.presentation > end + Self.maximumAudioLag, !audio.covers(end) {
                try audio.padWithSilence(to: end)
            }
            if isLast, hasEnded { break }
        }
        if !audio.covers(end) { try audio.padWithSilence(to: end) }
        let samples = Array(video.prefix(cut ?? video.count))
        guard !samples.isEmpty else {
            nextSegment = nil
            throw CastRemuxError.failed
        }
        video.removeFirst(samples.count)
        let sound = audio.take(until: end)
        nextSegment = index + 1
        let times = samples.map(\.presentation)
        let videoEnd = needsKeyframe ? end : Self.end(of: times)
        let previous = samples[0].isKeyframe ? nil : reordering
        reordering = FragmentedMP4.reordering(times, end: videoEnd, continuing: previous)
        return FragmentedMP4.segment(
            sequence: index,
            video: samples,
            videoEnd: videoEnd,
            audio: sound.frames,
            firstAudioFrame: sound.first,
            reordering: previous
        )
    }

    private static func end(of times: [Int64]) -> Int64 {
        let last = times.sorted().suffix(2)
        guard let first = last.first, let final = last.last else { return 0 }
        return final + max(1, final - first)
    }

    private func cutIndex(_ end: Int64, _ needsKeyframe: Bool) -> Int? {
        video.firstIndex { ($0.isKeyframe || !needsKeyframe) && $0.presentation >= end - Self.boundaryTolerance }
    }

    private func seek(to index: Int) throws {
        guard let context, let stream = context.pointee.streams[Int(videoIndex)] else { throw CastRemuxError.failed }
        let target = av_rescale_q_rnd(
            plan.starts[index] + videoOrigin,
            AVRational(num: 1, den: Int32(HLSSegmentPlan.timescale)),
            stream.pointee.time_base,
            AV_ROUND_NEAR_INF
        )
        guard av_seek_frame(context, videoIndex, target, AVSEEK_FLAG_BACKWARD) >= 0 else { throw CastRemuxError.failed }
        video.removeAll()
        isWaitingForKeyframe = true
        hasEnded = false
        waitingStart = plan.starts[index]
        try audio.restart(at: plan.starts[index])
    }

    private func readPacket() throws {
        guard let context, let packet else { throw CastRemuxError.failed }
        let status = av_read_frame(context, packet)
        if status < 0 {
            let isEnd = status == Self.endOfFile
            guard isEnd, !interruption.isCancelled else {
                nextSegment = nil
                throw CastRemuxError.failed
            }
            hasEnded = true
            return
        }
        defer { av_packet_unref(packet) }
        guard let stream = context.pointee.streams[Int(packet.pointee.stream_index)] else { return }
        let stamp = packet.pointee.pts != Int64.min ? packet.pointee.pts : packet.pointee.dts
        guard stamp != Int64.min, let bytes = packet.pointee.data else { return }
        let time = Self.ticks(stamp, stream.pointee.time_base) - videoOrigin
        if packet.pointee.stream_index == audioIndex {
            try audio.decode(packet, time: time)
        } else if packet.pointee.stream_index == videoIndex {
            let isKeyframe = packet.pointee.flags & AV_PKT_FLAG_KEY != 0
            if isWaitingForKeyframe {
                guard isKeyframe, time >= waitingStart - Self.boundaryTolerance else { return }
                isWaitingForKeyframe = false
            }
            guard time >= 0 else { return }
            video.append(.init(
                presentation: time,
                isKeyframe: isKeyframe,
                data: Data(bytes: bytes, count: Int(packet.pointee.size))
            ))
        }
    }

    private static let endOfFile: Int32 = -0x2046_4F45

    private static func ticks(_ value: Int64, _ base: AVRational) -> Int64 {
        av_rescale_q(value, base, AVRational(num: 1, den: Int32(HLSSegmentPlan.timescale)))
    }

    private static func duration(
        _ input: UnsafeMutablePointer<AVFormatContext>,
        _ video: UnsafeMutablePointer<AVStream>
    ) -> Int64 {
        if input.pointee.duration > 0 {
            return ticks(input.pointee.duration, AVRational(num: 1, den: 1_000_000))
        }
        return video.pointee.duration > 0 ? ticks(video.pointee.duration, video.pointee.time_base) : 0
    }

    private static func bandwidth(_ input: UnsafeMutablePointer<AVFormatContext>, _ length: Int64) -> Int64 {
        let size = max(0, avio_size(input.pointee.pb))
        return max(1_000_000, size * 8 / max(1, length / HLSSegmentPlan.timescale))
    }

    private static func keyframes(_ stream: UnsafeMutablePointer<AVStream>) -> [(time: Int64, offset: Int64)] {
        (0..<avformat_index_get_entries_count(stream)).compactMap { index in
            guard let entry = avformat_index_get_entry(stream, index),
                  entry.pointee.flags & AVINDEX_KEYFRAME != 0 else { return nil }
            return (entry.pointee.timestamp, entry.pointee.pos)
        }
    }

    static func canPlay(_ codec: AVCodecID) -> Bool { receiverVideo.contains(codec.rawValue) }

    private static func isPicture(_ stream: UnsafeMutablePointer<AVStream>) -> Bool {
        stream.pointee.codecpar.pointee.codec_type == AVMEDIA_TYPE_VIDEO
            && stream.pointee.disposition & AV_DISPOSITION_ATTACHED_PIC == 0
    }

    private static func isVideo(_ stream: UnsafeMutablePointer<AVStream>) -> Bool {
        let parameters = stream.pointee.codecpar.pointee
        return isPicture(stream)
            && (parameters.codec_id == AV_CODEC_ID_H264 || parameters.codec_id == AV_CODEC_ID_HEVC)
    }

    private static func chooseAudio(
        _ streams: [UnsafeMutablePointer<AVStream>],
        _ choice: CastAudioChoice
    ) -> UnsafeMutablePointer<AVStream>? {
        if streams.indices.contains(choice.index) { return streams[choice.index] }
        if let wanted = CastLanguage.normalized(choice.language),
           let match = streams.first(where: { CastLanguage.normalized(metadata($0, "language")) == wanted }) { return match }
        return streams.first { $0.pointee.disposition & AV_DISPOSITION_DEFAULT != 0 } ?? streams.first
    }

    private static func metadata(_ stream: UnsafeMutablePointer<AVStream>, _ key: String) -> String? {
        av_dict_get(stream.pointee.metadata, key, nil, 0).map { String(cString: $0.pointee.value) }
    }

    private static func openInput(
        url: String,
        headers: [String: String],
        interruption: Interruption
    ) throws -> UnsafeMutablePointer<AVFormatContext>? {
        var context = avformat_alloc_context()
        context?.pointee.interrupt_callback.callback = { opaque in
            guard let opaque else { return 0 }
            return Unmanaged<Interruption>.fromOpaque(opaque).takeUnretainedValue().isCancelled ? 1 : 0
        }
        context?.pointee.interrupt_callback.opaque = Unmanaged.passUnretained(interruption).toOpaque()
        var options: OpaquePointer?
        defer { av_dict_free(&options) }
        let agent = headers.first { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame }?.value
        let others = headers.filter { $0.key.caseInsensitiveCompare("User-Agent") != .orderedSame }
        if !others.isEmpty { av_dict_set(&options, "headers", others.map { "\($0): \($1)\r\n" }.joined(), 0) }
        if let agent { av_dict_set(&options, "user_agent", agent, 0) }
        if url.lowercased().hasPrefix("http") {
            for (key, value) in [
                ("rw_timeout", "15000000"), ("reconnect", "1"), ("reconnect_on_network_error", "1"),
                ("reconnect_delay_max", "12"), ("reconnect_on_http_error", "429,5xx"),
            ] { av_dict_set(&options, key, value, 0) }
        }
        guard avformat_open_input(&context, url, nil, &options) >= 0 else { throw CastRemuxError.failed }
        return context
    }
}
