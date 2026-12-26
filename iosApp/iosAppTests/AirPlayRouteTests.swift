import AVFoundation
import XCTest
@testable import Nuvio

final class AirPlayRouteTests: XCTestCase {
    func testRecognisesReceiversWithVideo() {
        let tv = AirPlayReceiver(name: "TV", record: ["features": "0x7F8AD0,0xB8BCF46", "model": "TV"])
        XCTAssertTrue(tv.supportsVideo)
        XCTAssertTrue(tv.mayOfferDlna)
        let speaker = AirPlayReceiver(name: "Speaker", record: ["features": "0x4A7FCA00,0x3C354BD0", "model": "AudioAccessory5,1"])
        XCTAssertFalse(speaker.supportsVideo)
        let box = AirPlayReceiver(name: "Box", record: ["features": "0x1", "model": "AppleTV11,1"])
        XCTAssertTrue(box.supportsVideo)
        XCTAssertFalse(box.mayOfferDlna)
        XCTAssertFalse(AirPlayReceiver(name: "Unknown", record: [:]).supportsVideo)
    }

    func testAdoptsOnlyRoutesWithVideo() {
        var adoption = AirPlayRouteAdoption()
        XCTAssertFalse(adoption.shouldAdopt(route: nil, supportsVideo: nil))
        XCTAssertFalse(adoption.shouldAdopt(route: "Speaker", supportsVideo: false))
        XCTAssertFalse(adoption.shouldAdopt(route: "Unknown", supportsVideo: nil))
        XCTAssertTrue(adoption.shouldAdopt(route: "TV", supportsVideo: true))
    }

    func testDoesNotReturnToAStoppedRouteUntilItIsChosenAgain() {
        var adoption = AirPlayRouteAdoption()
        adoption.decline()
        XCTAssertFalse(adoption.shouldAdopt(route: "TV", supportsVideo: true))
        XCTAssertFalse(adoption.shouldAdopt(route: nil, supportsVideo: nil))
        XCTAssertTrue(adoption.shouldAdopt(route: "TV", supportsVideo: true))
    }

    func testChoosingAReceiverRoutesTheAppAsVideo() {
        VideoRouteSession.prepareForReceiver()
        let session = AVAudioSession.sharedInstance()
        XCTAssertEqual(session.category, .playback)
        XCTAssertEqual(session.routeSharingPolicy, .longFormVideo)
        XCTAssertFalse(VideoRouteSession.prefersLocalOutput)
    }
}
