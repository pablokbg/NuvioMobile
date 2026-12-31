import XCTest
@testable import Nuvio

final class CastSubtitleTests: XCTestCase {
    func testShowsTheChosenSubtitleWhenTheReceiverPicksAnother() {
        let tracks: [NSNumber] = [1, 2, 3]
        XCTAssertEqual(CastTextTracks.selection(tracks, active: [], slot: 0), [1])
        XCTAssertEqual(CastTextTracks.selection(tracks, active: [1], slot: 2), [3])
        XCTAssertEqual(CastTextTracks.selection(tracks, active: [1], slot: nil), [])
    }

    func testKeepsTheReceiverSelectionWhenItIsRight() {
        let tracks: [NSNumber] = [1, 2, 3]
        XCTAssertNil(CastTextTracks.selection(tracks, active: [9, 3], slot: 2))
        XCTAssertNil(CastTextTracks.selection(tracks, active: [9], slot: nil))
        XCTAssertNil(CastTextTracks.selection([], active: [], slot: 0))
    }

    func testParsesSrtKeepingLines() {
        let cues = CastSubtitleParser.parse(Data("1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>Hola</i>\r\n- ¿Qué?\r\n\r\n".utf8))
        XCTAssertEqual(cues, [CastSubtitleCue(startMs: 1_500, endMs: 3_000, text: "Hola\n- ¿Qué?")])
    }

    func testParsesWebVTTWithSettings() {
        let cues = CastSubtitleParser.parse(Data("WEBVTT\n\nid\n01:02.250 --> 01:04.000 line:0\nA &amp; B\n".utf8))
        XCTAssertEqual(cues, [CastSubtitleCue(startMs: 62_250, endMs: 64_000, text: "A & B")])
    }

    func testParsesAdvancedSubtitles() {
        let text = "[Events]\nFormat: Layer, Start, End\n"
            + "Dialogue: 0,0:00:02.00,0:00:04.50,Default,,0,0,0,,{\\an8}Uno, dos\\Ntres\n"
            + "Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\p1}m 0 0 l 1 1\n"
        XCTAssertEqual(
            CastSubtitleParser.parse(Data(text.utf8)),
            [CastSubtitleCue(startMs: 2_000, endMs: 4_500, text: "Uno, dos\ntres")]
        )
    }

    func testReadsLegacyEncodings() throws {
        let data = try XCTUnwrap("1\n00:00:01,000 --> 00:00:02,000\n¿Mañana?\n".data(using: .windowsCP1252))
        XCTAssertEqual(CastSubtitleParser.parse(data).first?.text, "¿Mañana?")
    }

    func testWritesBothFormats() {
        let cues = [CastSubtitleCue(startMs: 3_723_004, endMs: 3_724_000, text: "a < b\nc")]
        XCTAssertEqual(CastSubtitleFormat.srt(cues), "1\r\n01:02:03,004 --> 01:02:04,000\r\na < b\r\nc\r\n\r\n")
        XCTAssertTrue(CastSubtitleFormat.webVTT(cues).hasSuffix("01:02:03.004 --> 01:02:04.000\na &lt; b\nc\n\n"))
    }

    func testDelayDropsCuesBeforeTheStart() {
        let cue = CastSubtitleCue(startMs: 1_000, endMs: 2_000, text: "a")
        XCTAssertNil(cue.shifted(by: -2_000))
        XCTAssertEqual(cue.shifted(by: -1_500), CastSubtitleCue(startMs: 0, endMs: 500, text: "a"))
    }

    func testReadsMatroskaTracksAndCues() throws {
        let file = MatroskaSample()
        let header = try XCTUnwrap(MatroskaSubtitleIndex.header(file.bytes))
        XCTAssertEqual(header.tracks.map(\.language), ["spa", "eng"])
        let track = try XCTUnwrap(MatroskaSubtitleIndex.choose(header.tracks, index: 1, language: nil))
        let cues = Array(file.bytes[Int(header.cuesPosition)...])
        let point = try XCTUnwrap(MatroskaSubtitleIndex.points(cues, track: track.number, header: header).first)
        let window = Array(file.bytes[Int(point.cluster + point.offset)...])
        XCTAssertEqual(
            MatroskaSubtitleIndex.cue(window, point: point, track: track, timescale: header.timescale),
            CastSubtitleCue(startMs: 5_000, endMs: 6_500, text: "Hello")
        )
    }

    func testChoosesTracks() {
        let tracks = [track(1, "S_TEXT/UTF8", "spa", forced: true), track(2, "S_TEXT/UTF8", "es-ES"), track(3, "S_HDMV/PGS", "eng")]
        XCTAssertEqual(MatroskaSubtitleIndex.choose(tracks, index: 0, language: "en")?.number, 1)
        XCTAssertEqual(MatroskaSubtitleIndex.choose(tracks, index: -1, language: "es")?.number, 2)
        XCTAssertNil(MatroskaSubtitleIndex.choose(tracks, index: 2, language: nil))
        XCTAssertNil(MatroskaSubtitleIndex.choose(tracks, index: -1, language: "en"))
    }

    func testIgnoresBrokenFiles() {
        XCTAssertNil(MatroskaSubtitleIndex.header([]))
        XCTAssertNil(MatroskaSubtitleIndex.header([0x1A, 0x45, 0xDF, 0xA3, 0xFF]))
        XCTAssertNil(MatroskaSubtitleIndex.header(Array(MatroskaSample().bytes.prefix(60))))
    }

    func testSubtitlesAddressKeepsTheScheme() {
        XCTAssertEqual(
            CastMediaServer.subtitlesAddress(forVideo: "http://10.0.0.2:5000/token/video.mkv"),
            "http://10.0.0.2:5000/token/video.srt"
        )
        XCTAssertEqual(CastMediaServer.subtitlesAddress(forVideo: "http://10.0.0.2/video"), "http://10.0.0.2/video.srt")
    }

    func testPlaylistOffersTheSubtitles() {
        let playlist = CastInitialization.addingSubtitles(to: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmedia.m3u8\n", language: "es")
        XCTAssertTrue(playlist.contains("TYPE=SUBTITLES,GROUP-ID=\"subtitles\""))
        XCTAssertTrue(playlist.contains("#EXT-X-STREAM-INF:BANDWIDTH=1,SUBTITLES=\"subtitles\"\nmedia.m3u8"))
    }

    func testWaitsForTheFileAndAppliesTheDelay() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        try Data("1\n00:00:01,000 --> 00:00:02,000\na\n\n2\n00:01:00,000 --> 00:01:01,000\nb\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let choice = try XCTUnwrap(CastSubtitleChoice(url: file.absoluteString, trackIndex: -1, language: "spa", delayMs: 500))
        let subtitles = CastSubtitles(choice, videoURL: "", headers: [:], startMs: 0, onUnavailable: { XCTFail("unavailable") })
        XCTAssertEqual(subtitles.language, "es")
        let answered = expectation(description: "cues")
        answered.expectedFulfillmentCount = 2
        subtitles.overlapping(startMs: 0, endMs: 10_000) { cues in
            XCTAssertEqual(cues, [CastSubtitleCue(startMs: 1_500, endMs: 2_500, text: "a")])
            answered.fulfill()
        }
        subtitles.overlapping(startMs: 0, endMs: .max) { cues in
            XCTAssertEqual(cues.count, 2)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
    }

    func testReportsMissingSubtitles() throws {
        let choice = try XCTUnwrap(CastSubtitleChoice(url: "file:///missing.srt", trackIndex: -1, language: "", delayMs: 0))
        let reported = expectation(description: "unavailable")
        let subtitles = CastSubtitles(choice, videoURL: "", headers: [:], startMs: 0) { reported.fulfill() }
        wait(for: [reported], timeout: 5)
        withExtendedLifetime(subtitles) {}
        XCTAssertNil(CastSubtitleChoice(url: "", trackIndex: -1, language: "", delayMs: 0))
    }

    private func track(_ number: UInt64, _ codec: String, _ language: String, forced: Bool = false) -> MatroskaSubtitleTrack {
        MatroskaSubtitleTrack(number: number, codec: codec, language: language, isForced: forced, compression: .none)
    }
}

private struct MatroskaSample {
    let bytes: [UInt8]

    init() {
        let tracks = Self.element([0x16, 0x54, 0xAE, 0x6B], Self.track(2, "spa") + Self.track(3, "eng"))
        let block = Self.element([0xA1], [0x83, 0, 0, 0] + Array("Hello".utf8))
        let group = Self.element([0xA0], block + Self.element([0x9B], [0x05, 0xDC]))
        let time = Self.element([0xE7], [0x13, 0x88])
        let cluster = Self.element([0x1F, 0x43, 0xB6, 0x75], time + group)
        let seekSize = 24
        let clusterPosition = seekSize + tracks.count
        let position = Self.element([0xF7], [3]) + Self.element([0xF1], [UInt8(clusterPosition)])
            + Self.element([0xF0], [UInt8(time.count)])
        let point = Self.element([0xBB], Self.element([0xB3], [0x13, 0x88]) + Self.element([0xB7], position))
        let cuesPosition = clusterPosition + cluster.count
        let seek = Self.element([0x53, 0xAB], [0x1C, 0x53, 0xBB, 0x6B])
            + Self.element([0x53, 0xAC], [UInt8(cuesPosition >> 8), UInt8(cuesPosition & 0xFF)])
        let seekHead = Self.element([0x11, 0x4D, 0x9B, 0x74], Self.element([0x4D, 0xBB], seek))
        precondition(seekHead.count == seekSize)
        let segment = seekHead + tracks + cluster + Self.element([0x1C, 0x53, 0xBB, 0x6B], point)
        bytes = Self.element([0x1A, 0x45, 0xDF, 0xA3], []) + Self.element([0x18, 0x53, 0x80, 0x67], segment)
    }

    private static func track(_ number: UInt8, _ language: String) -> [UInt8] {
        element([0xAE], element([0xD7], [number]) + element([0x83], [17])
            + element([0x86], Array("S_TEXT/UTF8".utf8)) + element([0x22, 0xB5, 0x9C], Array(language.utf8)))
    }

    private static func element(_ id: [UInt8], _ body: [UInt8]) -> [UInt8] {
        id + [0x40 | UInt8(body.count >> 8), UInt8(body.count & 0xFF)] + body
    }
}
