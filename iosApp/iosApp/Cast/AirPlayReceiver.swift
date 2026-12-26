import Foundation

struct AirPlayReceiver: Equatable {
    private static let appleModels = ["AppleTV", "Mac", "AudioAccessory", "iPhone", "iPad"]

    let name: String
    let supportsVideo: Bool
    let mayOfferDlna: Bool

    init(name: String, record: [String: String]) {
        self.name = name
        let features = Self.features(record["features"] ?? "")
        supportsVideo = features & (1 | 1 << 49) != 0
        let model = record["model"] ?? ""
        mayOfferDlna = supportsVideo && !Self.appleModels.contains { model.hasPrefix($0) }
    }

    private static func features(_ value: String) -> UInt64 {
        let words = value.split(separator: ",").map {
            UInt64($0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "0x", with: ""), radix: 16) ?? 0
        }
        return (words.first ?? 0) | (words.count > 1 ? words[1] << 32 : 0)
    }
}
