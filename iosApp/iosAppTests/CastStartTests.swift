import AVFoundation
import XCTest
@testable import Nuvio

final class CastStartTests: XCTestCase {
    func testResumesWhereTheReceiverWasInterrupted() {
        var recovery = CastRecovery()
        XCTAssertNil(recovery.resumePosition(now: 0))
        for second in 0...10 { recovery.observe(positionMs: Int64(100 + second) * 1000, isPlaying: true, now: TimeInterval(second)) }
        XCTAssertFalse(recovery.wasInterrupted(now: 11))
        recovery.observe(positionMs: 160_000, isPlaying: true, now: 55)
        recovery.observe(positionMs: 161_000, isPlaying: true, now: 56)
        XCTAssertTrue(recovery.wasInterrupted(now: 57))
        XCTAssertEqual(recovery.resumePosition(now: 57), 110_000)
        XCTAssertNil(recovery.resumePosition(now: 58))
    }

    func testDoesNotResumeAPausedVideo() {
        var recovery = CastRecovery()
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        recovery.paused()
        recovery.moved(to: 40_000)
        XCTAssertNil(recovery.resumePosition(now: 6))
        recovery.observe(positionMs: 41_000, isPlaying: true, now: 7)
        XCTAssertEqual(recovery.resumePosition(now: 8), 41_000)
    }

    func testLeavesTheReceiverAloneAfterALongAbsence() {
        var recovery = CastRecovery()
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        var late = recovery
        XCTAssertNil(late.resumePosition(now: 300))
        late.observe(positionMs: 7_000, isPlaying: false, now: 300)
        XCTAssertNil(late.resumePosition(now: 301))
        XCTAssertEqual(recovery.resumePosition(now: 100), 6_000)
    }

    func testGivesUpOnAVideoThatKeepsFailing() {
        var recovery = CastRecovery()
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        XCTAssertEqual(recovery.resumePosition(now: 6), 6_000)
        for second in 10...15 { recovery.observe(positionMs: 6_500, isPlaying: true, now: TimeInterval(second)) }
        XCTAssertNil(recovery.resumePosition(now: 16))
        for second in 16...80 { recovery.observe(positionMs: Int64(second) * 1000, isPlaying: true, now: TimeInterval(second)) }
        XCTAssertEqual(recovery.resumePosition(now: 81), 80_000)
    }

    func testNoticesAVideoThatKeepsRestarting() {
        func play(_ recovery: inout CastRecovery, from start: Int, to end: Int) {
            for second in start...end { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        }
        var recovery = CastRecovery()
        play(&recovery, from: 0, to: 100)
        XCTAssertNotNil(recovery.resumePosition(now: 101))
        XCTAssertFalse(recovery.isUnstable)
        play(&recovery, from: 110, to: 200)
        var later = recovery
        XCTAssertNotNil(recovery.resumePosition(now: 201))
        XCTAssertTrue(recovery.isUnstable)
        recovery.startAgain()
        XCTAssertFalse(recovery.isUnstable)
        play(&later, from: 201, to: 800)
        XCTAssertNotNil(later.resumePosition(now: 801))
        XCTAssertFalse(later.isUnstable)
    }

    func testToleratesMoreRestartsWhenTheNetworkFails() {
        var recovery = CastRecovery()
        for outage in 0..<3 {
            let start = outage * 150
            for second in start...(start + 100) {
                recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second))
            }
            XCTAssertFalse(recovery.isUnstable)
            XCTAssertNotNil(recovery.resumePosition(now: TimeInterval(start + 120)))
        }
        XCTAssertTrue(recovery.isUnstable)
    }

    func testKeepsWaitingForAReceiverThatCannotReachTheDevice() {
        var recovery = CastRecovery()
        XCTAssertFalse(recovery.canKeepWaiting(now: 0))
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        XCTAssertFalse(recovery.canKeepWaiting(now: 6))
        XCTAssertEqual(recovery.resumePosition(now: 6), 6_000)
        for time in stride(from: 15, through: 400, by: 10) {
            XCTAssertTrue(recovery.canKeepWaiting(now: TimeInterval(time)))
            recovery.waitForReceiver(now: TimeInterval(time))
        }
        XCTAssertFalse(recovery.canKeepWaiting(now: 430))
        var second = recovery
        for time in 410...430 { second.observe(positionMs: Int64(time) * 1000, isPlaying: true, now: TimeInterval(time)) }
        XCTAssertFalse(second.canKeepWaiting(now: 431))
        XCTAssertEqual(second.resumePosition(now: 431), 430_000)
        XCTAssertTrue(second.canKeepWaiting(now: 440))
    }

    func testWaitsForAKnownReceiverWhenAnotherVideoStarts() {
        var recovery = CastRecovery()
        recovery.startAgain()
        XCTAssertFalse(recovery.canKeepWaiting(now: 0))
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        recovery.startAgain()
        XCTAssertTrue(recovery.canKeepWaiting(now: 10))
        recovery.startAgain()
        XCTAssertTrue(recovery.canKeepWaiting(now: 20))
        recovery.waitForReceiver(now: 20)
        for time in stride(from: 30, through: 430, by: 10) { recovery.waitForReceiver(now: TimeInterval(time)) }
        XCTAssertFalse(recovery.canKeepWaiting(now: 441))
    }

    func testResumesAfterALongLostConnectionButNotAfterSleeping() {
        var recovery = CastRecovery()
        for second in 0...5 { recovery.observe(positionMs: Int64(second + 1) * 1000, isPlaying: true, now: TimeInterval(second)) }
        var asleep = recovery
        for time in stride(from: 6.0, through: 350, by: 1.5) { recovery.waitForReceiver(now: time) }
        XCTAssertEqual(recovery.resumePosition(now: 351), 6_000)
        asleep.waitForReceiver(now: 7)
        asleep.waitForReceiver(now: 300)
        XCTAssertFalse(asleep.canKeepWaiting(now: 301))
        XCTAssertNil(asleep.resumePosition(now: 301))
    }

    func testDiaryStaysSmall() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for index in 0..<200 { CastDiary.write("line \(index)\n", to: file, limit: 1_000) }
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 1_000)
        XCTAssertEqual(lines.last, "line 199")
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("line ") })
    }

    func testSearchesTheNetworkLessOftenOverTime() {
        let picking = (0..<240).filter { NuvioDlnaBridgeImpl.isSweepDue(tick: $0, isPicking: true) }
        XCTAssertEqual(picking, [0, 6, 16, 32, 80, 160])
        XCTAssertEqual((0..<480).filter { NuvioDlnaBridgeImpl.isSweepDue(tick: $0, isPicking: false) }, [0, 6, 240])
    }

    @MainActor
    func testBackgroundAudioPlaysAlongsideWhenACallBlocksIt() async throws {
        var isBlocked = true
        let session = AVAudioSession.sharedInstance()
        let keepAlive = CastKeepAlive(blockedTime: 1) { player in
            guard session.categoryOptions.contains(.mixWithOthers) || !isBlocked else { return false }
            return player.play()
        }
        keepAlive.start()
        XCTAssertEqual(keepAlive.player?.isPlaying, true)
        XCTAssertTrue(session.categoryOptions.contains(.mixWithOthers))

        try await Task.sleep(nanoseconds: 6_500_000_000)
        XCTAssertEqual(keepAlive.player?.isPlaying, true)

        isBlocked = false
        try await Task.sleep(nanoseconds: 6_500_000_000)
        XCTAssertEqual(keepAlive.player?.isPlaying, true)
        XCTAssertFalse(session.categoryOptions.contains(.mixWithOthers))
        keepAlive.stop()
    }

    func testNotesHowLongAPauseLastsAndWhy() {
        var pauses = CastPauses()
        XCTAssertNil(pauses.observe(isLoading: false, supply: .idle, now: 0))
        XCTAssertNil(pauses.observe(isLoading: true, supply: .preparing, now: 1))
        for second in 2...5 { XCTAssertNil(pauses.observe(isLoading: true, supply: .preparing, now: TimeInterval(second))) }
        XCTAssertNil(pauses.observe(isLoading: true, supply: .sending, now: 6))
        XCTAssertEqual(pauses.observe(isLoading: false, supply: .idle, now: 7), "loading for 6 s (preparing 4, sending 1)")
        XCTAssertNil(pauses.observe(isLoading: false, supply: .idle, now: 8))
        XCTAssertNil(pauses.observe(isLoading: true, supply: .idle, now: 9))
        XCTAssertEqual(pauses.observe(isLoading: false, supply: .idle, now: 11), "loading for 2 s (preparing 0, sending 0)")
    }

    func testPreparesMoreLightVideoAheadWithoutUsingMoreMemory() {
        func seconds(megabitsPerSecond: Double) -> Int {
            (0...120).last { CastReadAhead.allows(seconds: TimeInterval($0), bytes: Int(Double($0) * megabitsPerSecond * 125_000)) } ?? 0
        }
        XCTAssertEqual(seconds(megabitsPerSecond: 4), 60)
        XCTAssertEqual(seconds(megabitsPerSecond: 7), 45)
        XCTAssertEqual(seconds(megabitsPerSecond: 27), 14)
        XCTAssertEqual(seconds(megabitsPerSecond: 80), 6)
    }

    @MainActor
    func testBackgroundAudioComesBackWhenItStops() async throws {
        let keepAlive = CastKeepAlive()
        keepAlive.start()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let first = try XCTUnwrap(keepAlive.player)
        XCTAssertTrue(first.isPlaying)

        first.pause()
        XCTAssertEqual(keepAlive.player?.isPlaying, false)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(keepAlive.player?.isPlaying, true)

        let current = keepAlive.player
        try await Task.sleep(nanoseconds: 4_500_000_000)
        XCTAssertTrue(keepAlive.player === current)

        keepAlive.stop()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(keepAlive.player)
    }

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
        XCTAssertFalse(delivery.isTooSlow(now: 14))
        XCTAssertEqual(delivery.bitsPerSecond(now: 14), 32_000_000 / 14)
        send(14, 5)
        XCTAssertTrue(delivery.isTooSlow(now: 19))
        (0..<4).forEach { send(TimeInterval(20 + $0), 1) }
        XCTAssertFalse(delivery.isTooSlow(now: 24))
        XCTAssertEqual(delivery.bitsPerSecond(now: 24), 16_000_000)
    }

    func testNoticesASlowTransferBeforeItEnds() {
        var delivery = CastDelivery()
        let id = delivery.started(media: 2, bytes: 20_000_000, now: 10)
        XCTAssertFalse(delivery.isTooSlow(now: 18))
        XCTAssertTrue(delivery.isTooSlow(now: 18.5))
        XCTAssertLessThan(delivery.bitsPerSecond(now: 18.5), 30_000_000)
        delivery.dropped(id)
        XCTAssertFalse(delivery.isTooSlow(now: 40))
        XCTAssertEqual(delivery.bitsPerSecond(now: 40), 0)
    }

    func testForgivesAReceiverThatIsStillStarting() {
        var delivery = CastDelivery()
        func send(_ start: TimeInterval, _ length: TimeInterval) {
            let id = delivery.started(media: 4, bytes: 30_000_000, now: start)
            XCTAssertFalse(delivery.isTooSlow(now: start + length))
            delivery.finished(id, requested: start, now: start + length)
        }
        send(0, 5)
        send(5, 9)
        XCTAssertFalse(delivery.isTooSlow(now: 14))
        send(14, 3)
        XCTAssertFalse(delivery.isTooSlow(now: 17))
        send(17, 7)
        XCTAssertTrue(delivery.isTooSlow(now: 24))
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
