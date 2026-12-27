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
        delivery.finished(media: 4, wait: 9)
        XCTAssertFalse(delivery.isTooSlow)
        delivery.finished(media: 4, wait: 5)
        XCTAssertTrue(delivery.isTooSlow)
        (0..<4).forEach { _ in delivery.finished(media: 4, wait: 1) }
        XCTAssertFalse(delivery.isTooSlow)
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
