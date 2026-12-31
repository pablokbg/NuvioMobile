import AVFoundation
import XCTest
@testable import Nuvio

final class CastHLSServerTests: XCTestCase {
    func testKeepsAnsweringWhenReceiversCutConnections() async throws {
        let video = try await Self.video(seconds: 12)
        defer { try? FileManager.default.removeItem(at: video) }
        let remuxer = try XCTUnwrap(CastRemuxer.open(
            url: video.path,
            headers: [:],
            audio: .init(index: -1, language: nil),
            always: true
        ))
        let server = try XCTUnwrap(CastHLSServer(remuxer: remuxer, access: .host("127.0.0.1"), localAddress: "127.0.0.1"))
        defer { server.stop() }
        let started = await withCheckedContinuation { continuation in server.start { continuation.resume(returning: $0) } }
        let master = try XCTUnwrap(started.flatMap(URL.init))
        let port = try XCTUnwrap(master.port.map(UInt16.init))
        let folder = master.deletingLastPathComponent().path
        XCTAssertGreaterThan(Self.request("\(folder)/0.m4s", port: port, reading: .max), 1_000)
        let before = Self.openDescriptors()
        for _ in 0..<20 {
            for name in ["master.m3u8", "media.m3u8", "init.mp4", "0.m4s", "missing"] {
                XCTAssertGreaterThan(Self.request("\(folder)/\(name)", port: port, reading: .max), 0)
                _ = Self.request("\(folder)/\(name)", port: port, reading: 1)
            }
        }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertLessThan(Self.openDescriptors() - before, 20)
    }

    private static func request(_ path: String, port: UInt16, reading limit: Int) -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var noWait = linger(l_onoff: 1, l_linger: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_LINGER, &noWait, socklen_t(MemoryLayout<linger>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard status == 0 else { return 0 }
        let header = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        guard send(descriptor, header, header.utf8.count, 0) > 0 else { return 0 }
        var total = 0
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while total < limit {
            let count = recv(descriptor, &bytes, min(bytes.count, limit - total), 0)
            guard count > 0 else { break }
            total += count
        }
        return total
    }

    private static func openDescriptors() -> Int {
        (0..<8_192).filter { fcntl(Int32($0), F_GETFD) != -1 }.count
    }

    private static func video(seconds: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        picture.expectsMediaDataInRealTime = true
        sound.expectsMediaDataInRealTime = true
        writer.add(picture)
        writer.add(sound)
        guard writer.startWriting() else { throw writer.error ?? CastRemuxError.failed }
        writer.startSession(atSourceTime: .zero)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        for second in 0..<seconds {
            while !sound.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            sound.append(try silence(format, at: second))
            for frame in 0..<10 {
                while !picture.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
                adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: Int64(second * 10 + frame), timescale: 10))
            }
        }
        picture.markAsFinished()
        sound.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CastRemuxError.failed }
        return url
    }

    private static func silence(_ format: AVAudioFormat, at second: Int) throws -> CMSampleBuffer {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: format.formatDescription, sampleCount: 48_000,
            presentationTimeStamp: CMTime(value: Int64(second) * 48_000, timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        let result = try XCTUnwrap(sample)
        CMSampleBufferSetDataBufferFromAudioBufferList(
            result, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList
        )
        return result
    }
}
