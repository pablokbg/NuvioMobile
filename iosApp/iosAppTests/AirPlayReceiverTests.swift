import XCTest
@testable import Nuvio

final class AirPlayReceiverTests: XCTestCase {
    func testTelevisionsThatPlayVideoAreAccepted() {
        XCTAssertTrue(AirPlayReceiverBrowser.isTelevision(features: "0x7F8AD0,0xB8BCF46", model: "55QNED86A6A"))
        XCTAssertTrue(AirPlayReceiverBrowser.isTelevision(features: "0x445F8A01", model: "AppleTV6,2"))
    }

    func testComputersSpeakersAndUnknownDevicesAreIgnored() {
        XCTAssertFalse(AirPlayReceiverBrowser.isTelevision(features: "0x4A7FCFD5,0x38174FDE", model: "Mac17,9"))
        XCTAssertFalse(AirPlayReceiverBrowser.isTelevision(features: "0x4A7FCFD5,0x3C356BD0", model: "AudioAccessory5,1"))
        XCTAssertFalse(AirPlayReceiverBrowser.isTelevision(features: "0x445F8A00,0x1C340", model: "Speaker"))
        XCTAssertFalse(AirPlayReceiverBrowser.isTelevision(features: nil, model: nil))
    }
}
