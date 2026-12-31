import ComposeApp
import MediaPlayer
import XCTest
@testable import Nuvio

final class CastNowPlayingTests: XCTestCase {
    private var title: String? {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String
    }

    private var subtitle: String? {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtist] as? String
    }

    func testControlsStayWhenThePlayerCloses() {
        let bridge = FakeCastBridge()
        let cast = CastNowPlayingBridge(wrapping: bridge)
        let owner = FakeOwner()
        let player = PlayerNowPlayingController(owner: owner)
        load(cast)
        bridge.casting = true
        player.updateMetadata(title: "Movie", subtitle: "Episode", artworkUrl: nil)
        cast.onCastStateChanged()
        XCTAssertTrue(player.isCurrent)

        player.clear()
        player.invalidate()
        settle()
        XCTAssertNotNil(PlayerNowPlayingController.current)
        XCTAssertEqual(title, "Movie")
        XCTAssertEqual(subtitle, "Episode")

        bridge.casting = false
        cast.onCastStateChanged()
        settle()
        XCTAssertNil(PlayerNowPlayingController.current)
        XCTAssertNil(title)
    }

    func testANewPlayerTakesTheControlsBack() {
        let bridge = FakeCastBridge()
        let cast = CastNowPlayingBridge(wrapping: bridge)
        load(cast)
        bridge.casting = true
        cast.onCastStateChanged()
        XCTAssertEqual(title, "Loaded")

        let owner = FakeOwner()
        let player = PlayerNowPlayingController(owner: owner)
        player.updateMetadata(title: "Other", subtitle: nil, artworkUrl: nil)
        cast.onCastStateChanged()
        settle()
        XCTAssertTrue(player.isCurrent)
        XCTAssertEqual(title, "Other")

        player.invalidate()
        settle()
        XCTAssertEqual(title, "Loaded")
        bridge.casting = false
        cast.onCastStateChanged()
    }

    func testAnOldPlayerDoesNotClearTheNewOne() {
        let owner = FakeOwner()
        let old = PlayerNowPlayingController(owner: owner)
        let new = PlayerNowPlayingController(owner: owner)
        new.updateMetadata(title: "New", subtitle: nil, artworkUrl: nil)
        old.invalidate()
        settle()
        XCTAssertEqual(title, "New")
        XCTAssertTrue(MPRemoteCommandCenter.shared().pauseCommand.isEnabled)
        new.invalidate()
        XCTAssertNil(title)
        XCTAssertFalse(MPRemoteCommandCenter.shared().pauseCommand.isEnabled)
    }

    func testSeeksStayInsideTheVideo() {
        let bridge = FakeCastBridge()
        let cast = CastNowPlayingBridge(wrapping: bridge)
        bridge.position = 4_000
        cast.requestSystemSeekBy(-10_000, exact: true)
        XCTAssertEqual(bridge.soughtTo, 0)
        cast.requestSystemSeekBy(10_000, exact: true)
        XCTAssertEqual(bridge.soughtTo, 14_000)
    }

    private func load(_ cast: CastNowPlayingBridge) {
        cast.loadMedia(
            url: "http://localhost/video.mp4",
            title: "Loaded",
            subtitle: "",
            posterUrl: "",
            contentType: "video/mp4",
            startPositionMs: 0,
            headersJson: "",
            audioTrackIndex: -1,
            audioLanguage: "",
            subtitleUrl: "",
            subtitleTrackIndex: -1,
            subtitleLanguage: "",
            subtitleDelayMs: 0
        )
    }

    private func settle() {
        let settled = expectation(description: "main queue")
        DispatchQueue.main.async { DispatchQueue.main.async { settled.fulfill() } }
        wait(for: [settled], timeout: 2)
    }
}

private final class FakeOwner: NowPlayingOwner {
    var isSystemPlaying = false
    func requestSystemPlaying(_ playing: Bool) {}
    func requestSystemSeekTo(_ positionMs: Int64) {}
    func requestSystemSeekBy(_ offsetMs: Int64, exact: Bool) {}
}

private final class FakeCastBridge: NSObject, NuvioCastBridge {
    var casting = false
    var position: Int64 = 0
    var soughtTo: Int64?

    func setListener(listener: CastBridgeListener?) {}
    func loadMedia(
        url: String, title: String, subtitle: String, posterUrl: String, contentType: String,
        startPositionMs: Int64, headersJson: String, audioTrackIndex: Int32, audioLanguage: String,
        subtitleUrl: String, subtitleTrackIndex: Int32, subtitleLanguage: String, subtitleDelayMs: Int32
    ) {}
    func setSubtitleStyle(
        textColor: Int32,
        backgroundColor: Int32,
        outlineColor: Int32,
        fontSizeSp: Int32,
        bold: Bool,
        bottomOffset: Int32
    ) {}
    func startDiscovery() {}
    func stopDiscovery() {}
    func getDeviceCount() -> Int32 { 0 }
    func getDeviceId(at: Int32) -> String { "" }
    func getDeviceName(at: Int32) -> String { "" }
    func getDeviceModel(at: Int32) -> String { "" }
    func getDeviceAddress(at: Int32) -> String { "" }
    func watchReceivers(enabled: Bool) {}
    func connect(deviceId: String) {}
    func disconnect() {}
    func getConnectionState() -> Int32 { 3 }
    func getConnectedDeviceId() -> String { "" }
    func getConnectedDeviceName() -> String { "" }
    func getConnectedDeviceAddress() -> String { "" }
    func play() {}
    func pause() {}
    func seekTo(positionMs: Int64) { soughtTo = positionMs }
    func isCasting() -> Bool { casting }
    func getPositionMs() -> Int64 { position }
    func getDurationMs() -> Int64 { 60_000 }
    func getIsPlaying() -> Bool { casting }
    func getIsBuffering() -> Bool { false }
    func getReceiverBitsPerSecond() -> Int64 { 0 }
    func destroy() {}
}
