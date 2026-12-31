import XCTest
@testable import Nuvio

final class CastSessionTests: XCTestCase {
    func testClosesASuspendedSessionOnlyWhenItReturns() async {
        var ends: [Bool] = []
        let gate = CastSessionGate { ends.append($0) }
        gate.suspended()
        gate.end(stopCasting: true)
        gate.end(stopCasting: false)
        XCTAssertTrue(ends.isEmpty)
        XCTAssertTrue(gate.isClosing)
        XCTAssertFalse(gate.start { true })

        XCTAssertTrue(gate.resumed())
        await flushMainQueue()
        XCTAssertEqual(ends, [true])
        XCTAssertFalse(gate.isClosing)
        XCTAssertTrue(gate.start { true })
    }

    func testClosesAnActiveSessionAtOnce() {
        var ends: [Bool] = []
        let gate = CastSessionGate { ends.append($0) }
        gate.end(stopCasting: false)
        XCTAssertEqual(ends, [false])
        XCTAssertFalse(gate.isClosing)
    }

    func testKeepsTheSessionWhenTheSameReceiverIsChosenAgain() async {
        var ends: [Bool] = []
        let gate = CastSessionGate { ends.append($0) }
        gate.suspended()
        gate.end(stopCasting: true)
        gate.keep()
        XCTAssertFalse(gate.resumed())
        await flushMainQueue()
        XCTAssertTrue(ends.isEmpty)
    }

    func testForgetsThePendingCloseWhenTheSessionEnds() async {
        var ends: [Bool] = []
        let gate = CastSessionGate { ends.append($0) }
        gate.suspended()
        gate.end(stopCasting: true)
        gate.ended()
        XCTAssertFalse(gate.isSuspended)
        XCTAssertFalse(gate.resumed())
        await flushMainQueue()
        XCTAssertTrue(ends.isEmpty)
    }

    func testWaitsLongerForAnAirPlayReceiverWithoutNetwork() {
        let foreground = NuvioAirPlayBridgeImpl.lossGrace(hasWifi: true, isInBackground: false)
        let background = NuvioAirPlayBridgeImpl.lossGrace(hasWifi: true, isInBackground: true)
        let offline = NuvioAirPlayBridgeImpl.lossGrace(hasWifi: false, isInBackground: true)
        XCTAssertLessThan(foreground, background)
        XCTAssertLessThan(background, offline)
    }

    func testRemembersTheLastContactWithTheReceiver() {
        CastPulse.shared.contacted()
        XCTAssertTrue(CastPulse.shared.wasContacted(within: 5))
        XCTAssertFalse(CastPulse.shared.wasContacted(within: 0))
    }

    @MainActor
    func testSilentAudioSurvivesAnImmediateRestart() {
        let keepAlive = CastKeepAlive()
        keepAlive.start()
        keepAlive.stop()
        keepAlive.start()
        XCTAssertNotNil(keepAlive.player)
        XCTAssertTrue(CastAudioHold.isActive)
        keepAlive.stop()
        XCTAssertNil(keepAlive.player)
    }

    private func flushMainQueue() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}
