import Foundation
import Libavcodec
import Libavutil
import Libswresample

final class CastAudioConverter {
    static let sampleRate: Int64 = 48_000
    private static let frameLength = FragmentedMP4.audioFrameLength
    private static let tolerance: Int64 = 2_400
    private static let warmUpFrames: Int64 = 2

    private(set) var nextFrame: Int64 = 0
    private var decoder: UnsafeMutablePointer<AVCodecContext>?
    private var encoder: UnsafeMutablePointer<AVCodecContext>?
    private var frame: UnsafeMutablePointer<AVFrame>?
    private var packet: UnsafeMutablePointer<AVPacket>?
    private var resampler: OpaquePointer?
    private var resamplerInput: (rate: Int32, format: Int32, channels: Int32) = (0, -1, 0)
    private var left: [Float] = []
    private var right: [Float] = []
    private var cursor: Int64 = 0
    private var isAligned = false
    private var encoded: [Data] = []

    init(parameters: UnsafeMutablePointer<AVCodecParameters>) throws {
        frame = av_frame_alloc()
        packet = av_packet_alloc()
        guard frame != nil, packet != nil,
              let codec = avcodec_find_decoder(parameters.pointee.codec_id) else { throw CastRemuxError.unsupported }
        decoder = avcodec_alloc_context3(codec)
        guard avcodec_parameters_to_context(decoder, parameters) >= 0,
              avcodec_open2(decoder, codec, nil) >= 0 else { throw CastRemuxError.unsupported }
        try openEncoder()
    }

    deinit {
        avcodec_free_context(&decoder)
        avcodec_free_context(&encoder)
        av_frame_free(&frame)
        av_packet_free(&packet)
        swr_free(&resampler)
    }

    func describe(_ parameters: UnsafeMutablePointer<AVCodecParameters>) -> Bool {
        avcodec_parameters_from_context(parameters, encoder) >= 0
    }

    func restart(at time: Int64) throws {
        nextFrame = Self.firstFrame(at: time)
        cursor = max(0, nextFrame - Self.warmUpFrames) * Self.frameLength
        left.removeAll()
        right.removeAll()
        encoded.removeAll()
        isAligned = false
        avcodec_flush_buffers(decoder)
        swr_free(&resampler)
        try openEncoder()
    }

    func covers(_ time: Int64) -> Bool {
        nextFrame + Int64(encoded.count) >= Self.firstFrame(at: time)
    }

    func decode(_ input: UnsafeMutablePointer<AVPacket>, time: Int64) throws {
        guard avcodec_send_packet(decoder, input) >= 0, let frame else { return }
        var position = Self.samples(at: time)
        while avcodec_receive_frame(decoder, frame) >= 0 {
            defer { av_frame_unref(frame) }
            guard let samples = resample(frame) else { continue }
            append(samples, at: position)
            position += Int64(samples.left.count)
        }
        try encodeWholeFrames()
    }

    func padWithSilence(to time: Int64) throws {
        let missing = (Self.firstFrame(at: time) + Self.warmUpFrames) * Self.frameLength - cursor - Int64(left.count)
        guard missing > 0 else { return }
        appendSilence(Int(missing))
        try encodeWholeFrames()
    }

    func take(until time: Int64) -> (first: Int64, frames: [Data]) {
        let count = max(0, min(encoded.count, Int(Self.firstFrame(at: time) - nextFrame)))
        let result = (nextFrame, Array(encoded.prefix(count)))
        encoded.removeFirst(count)
        nextFrame += Int64(count)
        return result
    }

    private static func samples(at time: Int64) -> Int64 { time * sampleRate / HLSSegmentPlan.timescale }

    private static func firstFrame(at time: Int64) -> Int64 {
        (samples(at: max(0, time)) + frameLength - 1) / frameLength
    }

    private func append(_ samples: (left: [Float], right: [Float]), at position: Int64) {
        let gap = position - cursor - Int64(left.count)
        var skipped = 0
        if abs(gap) > (isAligned ? Self.tolerance : 0) {
            if gap > 0 { appendSilence(Int(gap)) } else { skipped = min(samples.left.count, Int(-gap)) }
        }
        guard skipped < samples.left.count else { return }
        isAligned = true
        left.append(contentsOf: samples.left[skipped...])
        right.append(contentsOf: samples.right[skipped...])
    }

    private func appendSilence(_ count: Int) {
        left.append(contentsOf: repeatElement(0, count: count))
        right.append(contentsOf: repeatElement(0, count: count))
    }

    private func encodeWholeFrames() throws {
        let length = Int(Self.frameLength)
        var offset = 0
        while left.count - offset >= length {
            try encode(offset)
            offset += length
            cursor += Self.frameLength
        }
        left.removeFirst(offset)
        right.removeFirst(offset)
    }

    private func encode(_ offset: Int) throws {
        guard let frame, let packet, let encoder else { throw CastRemuxError.failed }
        let length = Int(Self.frameLength)
        frame.pointee.nb_samples = Int32(length)
        frame.pointee.format = encoder.pointee.sample_fmt.rawValue
        frame.pointee.sample_rate = Int32(Self.sampleRate)
        frame.pointee.pts = cursor
        defer { av_frame_unref(frame) }
        guard av_channel_layout_copy(&frame.pointee.ch_layout, &encoder.pointee.ch_layout) >= 0,
              av_frame_get_buffer(frame, 0) >= 0,
              let first = frame.pointee.data.0, let second = frame.pointee.data.1 else { throw CastRemuxError.failed }
        left.withUnsafeBytes { memcpy(first, $0.baseAddress! + offset * 4, length * 4) }
        right.withUnsafeBytes { memcpy(second, $0.baseAddress! + offset * 4, length * 4) }
        guard avcodec_send_frame(encoder, frame) >= 0 else { throw CastRemuxError.failed }
        while avcodec_receive_packet(encoder, packet) >= 0 {
            defer { av_packet_unref(packet) }
            guard packet.pointee.pts >= 0, packet.pointee.pts / Self.frameLength >= nextFrame,
                  let data = packet.pointee.data else { continue }
            encoded.append(Data(bytes: data, count: Int(packet.pointee.size)))
        }
    }

    private func openEncoder() throws {
        avcodec_free_context(&encoder)
        guard let codec = avcodec_find_encoder_by_name("aac"),
              let context = avcodec_alloc_context3(codec) else { throw CastRemuxError.unsupported }
        encoder = context
        context.pointee.sample_fmt = AV_SAMPLE_FMT_FLTP
        context.pointee.sample_rate = Int32(Self.sampleRate)
        context.pointee.bit_rate = 192_000
        context.pointee.time_base = AVRational(num: 1, den: Int32(Self.sampleRate))
        context.pointee.flags |= AV_CODEC_FLAG_GLOBAL_HEADER
        av_channel_layout_default(&context.pointee.ch_layout, 2)
        guard avcodec_open2(context, codec, nil) >= 0 else { throw CastRemuxError.unsupported }
    }

    private func resample(_ frame: UnsafeMutablePointer<AVFrame>) -> (left: [Float], right: [Float])? {
        let input = (frame.pointee.sample_rate, frame.pointee.format, frame.pointee.ch_layout.nb_channels)
        if resampler == nil || input != resamplerInput {
            swr_free(&resampler)
            guard openResampler(frame) else { return nil }
            resamplerInput = input
        }
        let capacity = swr_get_out_samples(resampler, frame.pointee.nb_samples)
        guard capacity > 0, let source = frame.pointee.extended_data else { return nil }
        var left = [Float](repeating: 0, count: Int(capacity))
        var right = left
        let produced = left.withUnsafeMutableBytes { leftBytes in
            right.withUnsafeMutableBytes { rightBytes in
                var output: [UnsafeMutablePointer<UInt8>?] = [
                    leftBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    rightBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                ]
                let samples = UnsafeRawPointer(source).assumingMemoryBound(to: UnsafePointer<UInt8>?.self)
                return swr_convert(resampler, &output, capacity, samples, frame.pointee.nb_samples)
            }
        }
        guard produced > 0 else { return nil }
        return (Array(left.prefix(Int(produced))), Array(right.prefix(Int(produced))))
    }

    private func openResampler(_ frame: UnsafeMutablePointer<AVFrame>) -> Bool {
        var output = AVChannelLayout()
        var input = AVChannelLayout()
        defer {
            av_channel_layout_uninit(&output)
            av_channel_layout_uninit(&input)
        }
        av_channel_layout_default(&output, 2)
        if frame.pointee.ch_layout.order == AV_CHANNEL_ORDER_UNSPEC {
            av_channel_layout_default(&input, frame.pointee.ch_layout.nb_channels)
        } else {
            guard av_channel_layout_copy(&input, &frame.pointee.ch_layout) >= 0 else { return false }
        }
        let status = swr_alloc_set_opts2(
            &resampler,
            &output, AV_SAMPLE_FMT_FLTP, Int32(Self.sampleRate),
            &input, AVSampleFormat(rawValue: frame.pointee.format), frame.pointee.sample_rate,
            0, nil
        )
        return status >= 0 && swr_init(resampler) >= 0
    }
}
