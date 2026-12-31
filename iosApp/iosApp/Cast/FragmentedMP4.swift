import Foundation

enum FragmentedMP4 {
    struct VideoSample {
        let presentation: Int64
        let isKeyframe: Bool
        let data: Data
    }

    struct Reordering: Equatable {
        let delay: Int64
        let lastDecode: Int64
    }

    static let audioFrameLength: Int64 = 1024

    static func segment(
        sequence: Int,
        video: [VideoSample],
        videoEnd: Int64,
        audio: [Data],
        firstAudioFrame: Int64,
        reordering: Reordering? = nil
    ) -> Data {
        let timing = decodeTimes(video.map(\.presentation), end: videoEnd, continuing: reordering)
        var videoRun = Data()
        var hasEarlySamples = false
        for (index, sample) in video.enumerated() {
            videoRun.append(big32: timing.durations[index])
            videoRun.append(big32: UInt32(sample.data.count))
            videoRun.append(big32: sample.isKeyframe ? 0x0200_0000 : 0x0101_0000)
            let offset = Int32(clamping: sample.presentation - timing.decodes[index])
            hasEarlySamples = hasEarlySamples || offset < 0
            videoRun.append(big32: UInt32(bitPattern: offset))
        }
        var audioRun = Data()
        audio.forEach { audioRun.append(big32: UInt32($0.count)) }

        let videoBytes = video.reduce(0) { $0 + $1.data.count }
        func fragment(_ offset: Int) -> Data {
            var tracks = [track(
                id: 1,
                header: fullBox("tfhd", flags: 0x02_0000, big(1)),
                decodeTime: timing.decodes.first ?? 0,
                run: fullBox(
                    "trun",
                    version: hasEarlySamples ? 1 : 0,
                    flags: 0x000F01,
                    big(UInt32(video.count)) + big(UInt32(offset)) + videoRun
                )
            )]
            if !audio.isEmpty {
                tracks.append(track(
                    id: 2,
                    header: fullBox("tfhd", flags: 0x02_0028, big(2) + big(UInt32(audioFrameLength)) + big(0x0200_0000)),
                    decodeTime: firstAudioFrame * audioFrameLength,
                    run: fullBox(
                        "trun",
                        flags: 0x000201,
                        big(UInt32(audio.count)) + big(UInt32(offset + videoBytes)) + audioRun
                    )
                ))
            }
            return box("moof", fullBox("mfhd", flags: 0, big(UInt32(sequence + 1))) + tracks.reduce(Data(), +))
        }

        let headerLength = fragment(0).count
        var result = box("styp", Data("msdh".utf8) + big(0) + Data("msdhiso6".utf8))
        let audioBytes = audio.reduce(0) { $0 + $1.count }
        result.reserveCapacity(result.count + headerLength + 8 + videoBytes + audioBytes)
        result.append(fragment(headerLength + 8))
        result.append(big32: UInt32(8 + videoBytes + audioBytes))
        result.append(contentsOf: "mdat".utf8)
        video.forEach { result.append($0.data) }
        audio.forEach { result.append($0) }
        return result
    }

    static func reordering(_ presentations: [Int64], end: Int64, continuing previous: Reordering?) -> Reordering {
        Reordering(
            delay: delay(presentations, previous),
            lastDecode: decodeTimes(presentations, end: end, continuing: previous).decodes.last ?? 0
        )
    }

    private static func delay(_ presentations: [Int64], _ previous: Reordering?) -> Int64 {
        max(previous?.delay ?? 0, zip(presentations.sorted(), presentations).map { $0 - $1 }.max() ?? 0)
    }

    static func decodeTimes(
        _ presentations: [Int64],
        end: Int64,
        continuing previous: Reordering? = nil
    ) -> (decodes: [Int64], durations: [UInt32]) {
        let ordered = presentations.sorted()
        let delay = delay(presentations, previous)
        var decodes: [Int64] = []
        for (index, time) in ordered.enumerated() {
            decodes.append(max(time - delay, Int64(index), (decodes.last ?? previous?.lastDecode ?? -1) + 1))
        }
        let durations = decodes.indices.map { index -> UInt32 in
            let next = index + 1 < decodes.count ? decodes[index + 1] : max(end - delay, decodes[index] + 1)
            return UInt32(clamping: next - decodes[index])
        }
        return (decodes, durations)
    }

    private static func track(id: UInt32, header: Data, decodeTime: Int64, run: Data) -> Data {
        var time = Data()
        time.append(big32: UInt32(truncatingIfNeeded: decodeTime >> 32))
        time.append(big32: UInt32(truncatingIfNeeded: decodeTime))
        return box("traf", header + fullBox("tfdt", version: 1, flags: 0, time) + run)
    }

    private static func box(_ type: String, _ payload: Data) -> Data {
        big(UInt32(payload.count + 8)) + Data(type.utf8) + payload
    }

    private static func fullBox(_ type: String, version: UInt32 = 0, flags: UInt32, _ payload: Data) -> Data {
        box(type, big(version << 24 | flags) + payload)
    }

    private static func big(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

private extension Data {
    mutating func append(big32 value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
