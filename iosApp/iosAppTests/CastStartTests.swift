import XCTest
@testable import Nuvio

final class CastStartTests: XCTestCase {
    func testJumpsOnlyOnceTheVideoIsMoving() {
        var start = CastStart(positionMs: 60_000, contentType: "video/x-matroska")
        XCTAssertEqual(start.loadPositionMs, 0)
        XCTAssertEqual(advance(&start, 500), .wait)
        start.isLoaded = true
        XCTAssertEqual(advance(&start, 0), .wait)
        XCTAssertEqual(advance(&start, 300), .seek(60_000))
        XCTAssertEqual(advance(&start, 400), .wait)
        start.seekFinished(succeeded: true)
        XCTAssertEqual(advance(&start, 60_000), .wait)
        XCTAssertTrue(start.isPending)
        XCTAssertEqual(advance(&start, 60_200), .finished)
        XCTAssertFalse(start.isPending)
    }

    func testHlsStartsAtThePosition() {
        var start = CastStart(positionMs: 60_000, contentType: "application/x-mpegURL")
        XCTAssertEqual(start.loadPositionMs, 60_000)
        start.isLoaded = true
        XCTAssertEqual(advance(&start, 60_100), .finished)
    }

    func testFollowsANewPositionChosenWhileStarting() {
        var start = CastStart(positionMs: 60_000, contentType: "video/mp4")
        start.isLoaded = true
        XCTAssertEqual(advance(&start, 100), .seek(60_000))
        start.positionMs = 90_000
        start.seekFinished(succeeded: true)
        XCTAssertEqual(advance(&start, 60_100), .seek(90_000))
    }

    func testRetriesFailedJumpsAndGivesUp() {
        var start = CastStart(positionMs: 60_000, contentType: "video/mp4")
        start.isLoaded = true
        for _ in 1...3 {
            XCTAssertEqual(advance(&start, 100), .seek(60_000))
            start.seekFinished(succeeded: false)
        }
        XCTAssertEqual(advance(&start, 100), .finished)
    }

    func testStallsOnlyAfterRepeatedWaits() {
        var stall = CastStall()
        XCTAssertFalse((0...24).contains { stall.advance(isBuffering: true, now: TimeInterval($0)) })
        XCTAssertTrue(stall.advance(isBuffering: true, now: 25))
        stall.reset()
        XCTAssertFalse((100...300).contains { stall.advance(isBuffering: $0 % 10 == 0, now: TimeInterval($0)) })
        stall.reset()
        XCTAssertTrue((400...410).contains { stall.advance(isBuffering: true, isSlow: true, now: TimeInterval($0)) })
    }

    func testDeliveryIsSlowWhenItTakesLongerThanTheVideoItCarries() {
        var delivery = CastDelivery()
        func send(_ start: TimeInterval, _ length: TimeInterval, bytes: Int = 2_000_000) {
            let id = delivery.started(media: 4, bytes: bytes, now: start)
            delivery.finished(id, requested: start, now: start + length)
        }
        send(0, 9)
        XCTAssertFalse(delivery.isTooSlow(now: 9))
        send(9, 5)
        XCTAssertTrue(delivery.isTooSlow(now: 14))
        XCTAssertEqual(delivery.bitsPerSecond(now: 14), 32_000_000 / 14)
        (0..<4).forEach { send(TimeInterval(20 + $0), 1) }
        XCTAssertFalse(delivery.isTooSlow(now: 24))
        XCTAssertEqual(delivery.bitsPerSecond(now: 24), 16_000_000)
    }

    func testNoticesASlowTransferBeforeItEnds() {
        var delivery = CastDelivery()
        let id = delivery.started(media: 2, bytes: 20_000_000, now: 10)
        XCTAssertFalse(delivery.isTooSlow(now: 15))
        XCTAssertTrue(delivery.isTooSlow(now: 15.5))
        XCTAssertLessThan(delivery.bitsPerSecond(now: 15.5), 30_000_000)
        delivery.dropped(id)
        XCTAssertFalse(delivery.isTooSlow(now: 40))
        XCTAssertEqual(delivery.bitsPerSecond(now: 40), 0)
    }

    func testTimesOutUnlessPaused() {
        var start = CastStart(positionMs: 0, contentType: "video/mp4")
        XCTAssertEqual(advance(&start, 0, isPlaying: false, now: 0), .wait)
        XCTAssertEqual(advance(&start, 0, isPlaying: false, isPaused: true, now: 100), .wait)
        XCTAssertEqual(advance(&start, 0, isPlaying: false, now: 101), .wait)
        XCTAssertEqual(advance(&start, 0, isPlaying: false, now: 147), .timedOut)
    }

    private func advance(
        _ start: inout CastStart, _ positionMs: Int64, isPlaying: Bool = true, isPaused: Bool = false, now: TimeInterval = 0
    ) -> CastStart.Action {
        start.advance(isPlaying: isPlaying, isPaused: isPaused, positionMs: positionMs, now: now)
    }
}
