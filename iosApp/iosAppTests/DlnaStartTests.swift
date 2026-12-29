import XCTest
@testable import Nuvio

final class DlnaStartTests: XCTestCase {
    func testRetriesARejectedSeek() {
        var seek = DlnaSeek(positionMs: 3_600_000)
        XCTAssertTrue(seek.isDue(at: 100))
        seek.attempted(at: 100)
        seek.answered(accepted: false, at: 100)
        XCTAssertFalse(seek.isDue(at: 100.5))
        XCTAssertTrue(seek.isDue(at: 101))
        XCTAssertFalse(seek.hasLanded(at: 3_600_000))
        XCTAssertFalse(seek.isHopeless(at: 129))
        XCTAssertTrue(seek.isHopeless(at: 131))
    }

    func testWaitsForTheReceiverToReachThePosition() {
        var seek = DlnaSeek(positionMs: 3_600_000)
        seek.attempted(at: 100)
        seek.answered(accepted: true, at: 100)
        XCTAssertFalse(seek.hasLanded(at: 2_000))
        XCTAssertTrue(seek.hasLanded(at: 3_594_000))
        XCTAssertTrue(seek.hasLanded(at: nil))
        XCTAssertTrue(seek.isDue(at: 104))
    }

    func testTrustsAPositionThatKeepsMoving() {
        var clock = DlnaClock()
        clock.observe(0, at: 100)
        clock.observe(3_400_000, at: 101)
        XCTAssertFalse(clock.isMoving(at: 101))
        clock.observe(3_401_000, at: 102)
        XCTAssertFalse(clock.isMoving(at: 102))
        clock.observe(3_402_000, at: 103)
        XCTAssertTrue(clock.isMoving(at: 103))
        (104...106).forEach { clock.observe(3_402_000, at: TimeInterval($0)) }
        XCTAssertFalse(clock.isMoving(at: 106))
        clock.observe(3_403_000, at: 110)
        XCTAssertFalse(clock.isMoving(at: 110))
        clock.observe(60_000, at: 111)
        XCTAssertFalse(clock.isMoving(at: 111))
    }

    func testNoticesAFrozenReceiver() {
        var clock = DlnaClock()
        (100...130).forEach { clock.observe(0, at: TimeInterval($0)) }
        XCTAssertEqual(clock.stillTime(at: 130), 0)
        (131...140).forEach { clock.observe(Int64($0 - 130) * 1_000, at: TimeInterval($0)) }
        XCTAssertEqual(clock.stillTime(at: 141), 1)
        (141...160).forEach { clock.observe(10_000, at: TimeInterval($0)) }
        XCTAssertEqual(clock.stillTime(at: 160), 20)
        clock.observe(900_000, at: 161)
        XCTAssertEqual(clock.stillTime(at: 163), 2)
    }

    func testCoversOnlyLoadedSubtitles() {
        XCTAssertEqual(CastSubtitleBatch.covered(pending: [10, 20, 900, 950], around: 100), 20...900)
        XCTAssertEqual(CastSubtitleBatch.covered(pending: [10], around: 100), 10...Int64.max)
        XCTAssertEqual(CastSubtitleBatch.covered(pending: [], around: 100), CastSubtitleBatch.everything)
    }

    func testReadsSubtitlesFromTheViewedPosition() {
        let queue = MatroskaSubtitleQueue(startMs: 100_000)
        queue.fill([0, 60_000, 80_000, 200_000, 900_000].map {
            MatroskaSubtitlePoint(startMs: $0, durationMs: nil, cluster: 0, offset: 0)
        })
        XCTAssertEqual(queue.next()?.startMs, 80_000)
        queue.focus(910_000)
        XCTAssertEqual(queue.next()?.startMs, 900_000)
        XCTAssertEqual(queue.next()?.startMs, 0)
        queue.focus(60_000)
        XCTAssertEqual([queue.next(), queue.next(), queue.next()].map { $0?.startMs }, [60_000, 200_000, nil])
    }

    func testDeliversFinishedSubtitlesAtOnce() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        try Data("1\n00:00:01,000 --> 00:00:02,000\nHola\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let choice = try XCTUnwrap(CastSubtitleChoice(url: file.absoluteString, trackIndex: -1, language: "spa", delayMs: 0))
        let subtitles = CastSubtitles(choice, videoURL: "", headers: [:], startMs: 0, onUnavailable: { XCTFail("unavailable") })
        let delivery = CastSubtitleDelivery(subtitles, style: .standard, startMs: 0)
        let delivered = expectation(description: "file")
        delivery.file("srt") { data in
            XCTAssertTrue(String(decoding: data ?? Data(), as: UTF8.self).contains("Hola"))
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(delivery.isMissingCues(at: 3_600_000))
    }
}
