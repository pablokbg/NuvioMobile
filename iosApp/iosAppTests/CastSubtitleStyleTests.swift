import XCTest
@testable import Nuvio

final class CastSubtitleStyleTests: XCTestCase {
    private let cues = [CastSubtitleCue(startMs: 3_723_040, endMs: 3_724_000, text: "{a}\nb")]
    private let boxed = CastSubtitleStyle(
        Int32(bitPattern: 0xFFFF_D700), Int32(bitPattern: 0xAD1E_3A8A), 0, 27, true, 40
    )

    func testReadsColors() {
        let color = CastColor(argb: Int32(bitPattern: 0xAD1E_3A8A))
        XCTAssertEqual([color.red, color.green, color.blue], [30, 58, 138])
        XCTAssertEqual(color.css, "rgba(30,58,138,0.68)")
        XCTAssertEqual(color.ass, "&H528A3A1E")
        XCTAssertFalse(CastColor(argb: 0).isVisible)
    }

    func testWritesAdvancedSubtitlesWithABox() {
        let text = AdvancedSubtitleWriter.text(cues, style: boxed)
        XCTAssertTrue(text.contains("Style: Default,Arial,122,&H0000D7FF,&H0000D7FF,&H528A3A1E,&H528A3A1E,-1,"))
        XCTAssertTrue(text.contains(",3,6,0,2,60,60,216,1\r\n"))
        XCTAssertTrue(text.hasSuffix("Dialogue: 0,1:02:03.04,1:02:04.00,Default,,0,0,0,,(a)\\Nb\r\n"))
    }

    func testWritesAdvancedSubtitlesWithAnOutline() {
        let text = AdvancedSubtitleWriter.text(cues, style: .standard)
        XCTAssertTrue(text.contains("Style: Default,Arial,81,&H00FFFFFF,&H00FFFFFF,&H00000000,&HFF000000,0,"))
        XCTAssertTrue(text.contains(",1,3,0,2,60,60,108,1\r\n"))
    }

    func testAdvancedSubtitlesCanBeReadBack() {
        let text = AdvancedSubtitleWriter.text(cues, style: boxed)
        XCTAssertEqual(
            CastSubtitleParser.parse(Data(text.utf8)),
            [CastSubtitleCue(startMs: 3_723_040, endMs: 3_724_000, text: "(a)\nb")]
        )
    }

    func testAddsTheStyleToWebVTT() {
        let text = CastSubtitleFormat.webVTT(cues, style: boxed)
        XCTAssertTrue(text.contains(
            "STYLE\n::cue { color: rgba(255,215,0,1.00); background-color: rgba(30,58,138,0.68); "
                + "font-size: 150%; font-weight: bold; }\n\n"
        ))
        XCTAssertFalse(CastSubtitleFormat.webVTT(cues).contains("STYLE"))
    }

    func testListsOneTrackPerStyle() {
        let playlist = CastInitialization.addingSubtitles(to: "#EXT-X-STREAM-INF:BANDWIDTH=1\n", language: "es", slots: 3)
        XCTAssertEqual(playlist.components(separatedBy: "TYPE=SUBTITLES").count, 4)
        XCTAssertEqual(playlist.components(separatedBy: "DEFAULT=YES").count, 2)
        XCTAssertTrue(playlist.contains("URI=\"subtitles2.m3u8\""))
    }

    func testAddressFollowsTheFormat() {
        XCTAssertEqual(CastMediaServer.subtitlesAddress(forVideo: "http://a/t/v.mp4", format: "ass"), "http://a/t/v.ass")
    }
}
