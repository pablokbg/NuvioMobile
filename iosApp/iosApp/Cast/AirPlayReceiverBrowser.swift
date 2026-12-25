import Foundation
import Network

final class AirPlayReceiverBrowser {
    private var browser: NWBrowser?
    private let onChange: () -> Void
    private(set) var hasReceivers = false

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.update(results.contains { result in
                guard case .bonjour(let record) = result.metadata else { return false }
                return Self.isTelevision(features: record["features"], model: record["model"])
            })
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    private func update(_ value: Bool) {
        guard value != hasReceivers else { return }
        hasReceivers = value
        onChange()
    }

    static func isTelevision(features: String?, model: String?) -> Bool {
        let model = model ?? ""
        if ["Mac", "iMac", "AudioAccessory"].contains(where: model.hasPrefix) { return false }
        guard let features else { return false }
        let words = features.split(separator: ",").map {
            UInt32($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "0x", with: ""), radix: 16) ?? 0
        }
        let playsVideo = (words.first ?? 0) & 1 != 0
        let playsVideoV2 = words.count > 1 && words[1] & (1 << 17) != 0
        return playsVideo || playsVideoV2
    }
}
