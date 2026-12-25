import Foundation
import Libavcodec
import Libavformat
import Libavutil

enum CastInitialization {
    static func data(video: UnsafeMutablePointer<AVCodecParameters>, audio: CastAudioConverter) throws -> Data {
        var output: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_alloc_output_context2(&output, nil, "mp4", nil) >= 0, let context = output else {
            throw CastRemuxError.failed
        }
        defer { avformat_free_context(context) }
        guard let picture = avformat_new_stream(context, nil), let sound = avformat_new_stream(context, nil),
              avcodec_parameters_copy(picture.pointee.codecpar, video) >= 0,
              audio.describe(sound.pointee.codecpar) else { throw CastRemuxError.failed }
        picture.pointee.codecpar.pointee.codec_tag = tag(video.pointee.codec_id == AV_CODEC_ID_HEVC ? "hvc1" : "avc1")
        sound.pointee.codecpar.pointee.codec_tag = 0
        picture.pointee.time_base = AVRational(num: 1, den: Int32(HLSSegmentPlan.timescale))
        sound.pointee.time_base = AVRational(num: 1, den: Int32(CastAudioConverter.sampleRate))
        var options: OpaquePointer?
        defer { av_dict_free(&options) }
        av_dict_set(&options, "movflags", "frag_custom+empty_moov+default_base_moof", 0)
        av_dict_set(&options, "video_track_timescale", "\(HLSSegmentPlan.timescale)", 0)
        av_dict_set(&options, "use_editlist", "0", 0)
        guard avio_open_dyn_buf(&context.pointee.pb) >= 0 else { throw CastRemuxError.failed }
        let status = avformat_write_header(context, &options)
        avio_flush(context.pointee.pb)
        var bytes: UnsafeMutablePointer<UInt8>?
        let count = avio_close_dyn_buf(context.pointee.pb, &bytes)
        context.pointee.pb = nil
        defer { av_free(bytes) }
        guard status >= 0, count > 0, let bytes else { throw CastRemuxError.failed }
        return Data(bytes: bytes, count: Int(count))
    }

    static func masterPlaylist(video: UnsafeMutablePointer<AVCodecParameters>, bandwidth: Int64) throws -> String {
        guard let bytes = video.pointee.extradata, video.pointee.extradata_size > 0,
              let codec = videoCodec(
                  Data(bytes: bytes, count: Int(video.pointee.extradata_size)),
                  isHEVC: video.pointee.codec_id == AV_CODEC_ID_HEVC
              ) else { throw CastRemuxError.unsupported }
        let size = "\(video.pointee.width)x\(video.pointee.height)"
        return """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-STREAM-INF:BANDWIDTH=\(bandwidth),RESOLUTION=\(size),CODECS="\(codec),mp4a.40.2"
        media.m3u8

        """
    }

    static func videoCodec(_ configuration: Data, isHEVC: Bool) -> String? {
        let bytes = [UInt8](configuration)
        guard bytes.count > (isHEVC ? 12 : 3), bytes[0] == 1 else { return nil }
        guard isHEVC else { return String(format: "avc1.%02x%02x%02x", bytes[1], bytes[2], bytes[3]) }
        let space = ["", "A", "B", "C"][Int(bytes[1] >> 6)]
        let tier = bytes[1] & 0x20 == 0 ? "L" : "H"
        let compatibility = bytes[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let reversed = (0..<32).reduce(UInt32(0)) { $0 | ((compatibility >> $1) & 1) << (31 - $1) }
        var constraints = Array(bytes[6...11])
        while constraints.count > 1, constraints.last == 0 { constraints.removeLast() }
        let suffix = constraints.map { String(format: ".%X", $0) }.joined()
        return "hvc1.\(space)\(bytes[1] & 0x1F).\(String(reversed, radix: 16, uppercase: true)).\(tier)\(bytes[12])\(suffix)"
    }

    private static func tag(_ name: String) -> UInt32 {
        name.utf8.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }
}
