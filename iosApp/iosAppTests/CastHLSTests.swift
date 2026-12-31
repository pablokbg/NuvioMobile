import Libavcodec
import XCTest
@testable import Nuvio

final class CastHLSTests: XCTestCase {
    private let second = HLSSegmentPlan.timescale

    func testGroupsKeyframesIntoSegments() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: [0, 2, 5, 6, 12].map { $0 * second }, end: 15 * second))
        XCTAssertEqual(plan.starts, [0, 5, 12].map { $0 * second })
        XCTAssertEqual(plan.length(2), 3 * second)
    }

    func testHeavyVideoGetsShorterSegments() throws {
        let keyframes = (0..<20).map { Int64($0) * second }
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: keyframes, end: 20 * second, bandwidth: 97_000_000))
        XCTAssertEqual(plan.starts.prefix(3), [0, 2 * second, 4 * second])
        XCTAssertEqual(plan.index(atMs: 0), 0)
        XCTAssertEqual(plan.index(atMs: 3_999), 1)
        XCTAssertEqual(plan.index(atMs: 4_000), 2)
        XCTAssertEqual(plan.index(atMs: 99_000), 9)
    }

    func testSplitsLongHeavyStretches() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(
            keyframes: [0, 10, 20, 30].map { $0 * second },
            offsets: [0, 3_000_000, 27_000_000, 30_000_000],
            end: 40 * second,
            bandwidth: 6_000_000
        ))
        XCTAssertEqual(plan.count, 9)
        XCTAssertFalse(plan.isIndependent)
        XCTAssertTrue(plan.isIndependent(1))
        XCTAssertFalse(plan.isIndependent(2))
        XCTAssertEqual(plan.keyframe(before: 6), 1)
        XCTAssertEqual(plan.starts[7], 20 * second)
        XCTAssertEqual(plan.startMs(near: 18_000), 10_200)
        XCTAssertFalse(plan.mediaPlaylist.contains("#EXT-X-INDEPENDENT-SEGMENTS"))
    }

    func testKeepsLightStretchesWhole() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(
            keyframes: [0, 10, 20].map { $0 * second },
            offsets: [0, 3_000_000, 6_000_000],
            end: 30 * second,
            bandwidth: 2_400_000
        ))
        XCTAssertEqual(plan.starts, [0, 10, 20].map { $0 * second })
        XCTAssertTrue(plan.mediaPlaylist.contains("#EXT-X-INDEPENDENT-SEGMENTS"))
    }

    func testDecodeTimesContinueBetweenPieces() throws {
        let first = [Int64(0), 9_000, 3_000, 6_000]
        let second = [Int64(24_000), 18_000, 12_000, 15_000, 21_000]
        let previous = FragmentedMP4.reordering(first, end: 12_000, continuing: nil)
        let timing = FragmentedMP4.decodeTimes(second, end: 27_000, continuing: previous)
        XCTAssertGreaterThan(try XCTUnwrap(timing.decodes.first), previous.lastDecode)
        XCTAssertEqual(timing.decodes, timing.decodes.sorted())
        XCTAssertTrue(zip(timing.decodes, second).allSatisfy { $0 <= $1 })
    }

    func testRepeatedTimestampsDoNotCrash() {
        let samples = [Int64(0), 0, 0].map { FragmentedMP4.VideoSample(presentation: $0, isKeyframe: $0 == 0, data: Data([1])) }
        let data = FragmentedMP4.segment(sequence: 0, video: samples, videoEnd: second, audio: [], firstAudioFrame: 0)
        XCTAssertFalse(data.isEmpty)
    }

    func testKnowsWhichVideoReceiversPlay() {
        XCTAssertTrue(CastRemuxer.canPlay(AV_CODEC_ID_HEVC))
        XCTAssertTrue(CastRemuxer.canPlay(AV_CODEC_ID_AV1))
        XCTAssertFalse(CastRemuxer.canPlay(AV_CODEC_ID_VC1))
        XCTAssertFalse(CastRemuxer.canPlay(AV_CODEC_ID_MPEG2VIDEO))
    }

    func testTelevisionsKeepDolbyDigitalButNotDTS() {
        let television = CastAudioSupport.television.codecs
        XCTAssertTrue(television.isSuperset(of: [AV_CODEC_ID_AAC, AV_CODEC_ID_AC3, AV_CODEC_ID_EAC3].map(\.rawValue)))
        XCTAssertTrue(television.isDisjoint(with: [AV_CODEC_ID_DTS, AV_CODEC_ID_TRUEHD].map(\.rawValue)))
        XCTAssertFalse(CastAudioSupport.standard.codecs.contains(AV_CODEC_ID_AC3.rawValue))
    }

    func testStartsAtTheBeginningOfASegment() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: [0, 4, 8, 40].map { $0 * second }, end: 50 * second))
        XCTAssertEqual(plan.startMs(near: 0), 0)
        XCTAssertEqual(plan.startMs(near: 2_000), 200)
        XCTAssertEqual(plan.startMs(near: 7_900), 4_200)
        XCTAssertEqual(plan.startMs(near: 8_000), 8_200)
        XCTAssertEqual(plan.startMs(near: 30_000), 30_000)
    }

    func testReloadsWhenAJumpFindsTheReceiverFull() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: (0..<30).map { Int64($0) * 10 * second }, end: 300 * second))
        var memory = CastReceiverMemory()
        (10...13).forEach { memory.hold($0, bytes: 6_000_000) }
        func needsReload(to target: Int64) -> Bool {
            memory.needsReload(plan: plan, delivered: 13, from: 105_000, to: target)
        }
        XCTAssertTrue(needsReload(to: 20_000))
        XCTAssertTrue(needsReload(to: 95_000))
        XCTAssertTrue(needsReload(to: 250_000))
        XCTAssertFalse(needsReload(to: 115_000))
        memory.reset()
        XCTAssertFalse(needsReload(to: 20_000))
    }

    func testJumpsNormallyWhenTheReceiverHoldsLittle() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: (0..<30).map { Int64($0) * 10 * second }, end: 300 * second))
        var memory = CastReceiverMemory()
        (0...8).forEach { memory.hold($0, bytes: 9_000_000) }
        (10...13).forEach { memory.hold($0, bytes: 2_000_000) }
        XCTAssertFalse(memory.needsReload(plan: plan, delivered: 13, from: 105_000, to: 20_000))
        XCTAssertFalse(memory.needsReload(plan: plan, delivered: 13, from: 105_000, to: 250_000))
    }

    func testReturnsAFewSecondsWithoutReloadingLightVideo() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: (0..<30).map { Int64($0) * 10 * second }, end: 300 * second))
        var light = CastReceiverMemory()
        (8...13).forEach { light.hold($0, bytes: 5_000_000) }
        XCTAssertFalse(light.needsReload(plan: plan, delivered: 13, from: 105_000, to: 95_000))
        XCTAssertTrue(light.needsReload(plan: plan, delivered: 13, from: 105_000, to: 75_000))
        var heavy = CastReceiverMemory()
        (8...13).forEach { heavy.hold($0, bytes: 9_000_000) }
        XCTAssertTrue(heavy.needsReload(plan: plan, delivered: 13, from: 105_000, to: 95_000))
    }

    func testFindsTheNextStretchThatCanStart() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(
            keyframes: [0, 10, 20, 30].map { $0 * second },
            offsets: [0, 31_000_000, 62_000_000, 65_000_000],
            end: 40 * second,
            bandwidth: 20_000_000
        ))
        XCTAssertEqual(plan.nextStartMs(after: 8_700), 10_200)
        XCTAssertEqual(plan.nextStartMs(after: 10_200), 20_200)
        XCTAssertNil(plan.nextStartMs(after: 39_000))
    }

    func testRejectsUnusableIndexes() {
        XCTAssertNil(HLSSegmentPlan(keyframes: [], end: 10 * second))
        XCTAssertNil(HLSSegmentPlan(keyframes: [0], end: 61 * second))
    }

    func testPlaylistCoversTheWholeVideo() throws {
        let plan = try XCTUnwrap(HLSSegmentPlan(keyframes: [0, 5 * second], end: 12 * second))
        let playlist = plan.mediaPlaylist
        XCTAssertTrue(playlist.contains("#EXT-X-TARGETDURATION:7\n"))
        XCTAssertTrue(playlist.contains("#EXTINF:5.00000,\n0.m4s\n#EXTINF:7.00000,\n1.m4s\n#EXT-X-ENDLIST"))
    }

    func testDecodeTimesNeverPassPresentationTimes() {
        let presentations: [Int64] = [0, 12_000, 6_000, 3_000, 9_000]
        let timing = FragmentedMP4.decodeTimes(presentations, end: 15_000)
        XCTAssertEqual(timing.decodes, timing.decodes.sorted())
        XCTAssertEqual(Set(timing.decodes).count, presentations.count)
        zip(timing.decodes, presentations).forEach { XCTAssertLessThanOrEqual($0, $1) }
    }

    func testDataOffsetsPointInsideTheMediaBox() throws {
        let segment = FragmentedMP4.segment(
            sequence: 0,
            video: [.init(presentation: 0, isKeyframe: true, data: Data([1, 2, 3]))],
            videoEnd: 3_000,
            audio: [Data([9, 8])],
            firstAudioFrame: 0
        )
        let moof = try XCTUnwrap(segment.range(of: Data("moof".utf8))).lowerBound - 4
        let runs = segment.indices.filter { segment[$0...].starts(with: Data("trun".utf8)) }
        let offsets = runs.map { start in segment[(start + 12)..<(start + 16)].reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual(offsets.count, 2)
        XCTAssertEqual(Array(segment[(moof + offsets[0])...]), [1, 2, 3, 9, 8])
        XCTAssertEqual(Array(segment[(moof + offsets[1])...]), [9, 8])
    }

    func testCodecNames() {
        XCTAssertEqual(CastInitialization.videoCodec(Data([1, 0x64, 0, 0x28]), isHEVC: false), "avc1.640028")
        let hevc = Data([1, 0x02, 0x20, 0, 0, 0, 0x90, 0, 0, 0, 0, 0, 120])
        XCTAssertEqual(CastInitialization.videoCodec(hevc, isHEVC: true), "hvc1.2.4.L120.90")
        XCTAssertNil(CastInitialization.videoCodec(Data([0, 0, 0, 1]), isHEVC: false))
    }
}
