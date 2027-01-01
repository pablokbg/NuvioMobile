import Foundation

enum CastSupply { case idle, preparing, sending }

struct CastPauses {
    private static let longestSample: TimeInterval = 3

    private var startedAt: TimeInterval?
    private var sampledAt: TimeInterval = 0
    private var preparing: TimeInterval = 0
    private var sending: TimeInterval = 0

    mutating func observe(isLoading: Bool, supply: CastSupply, now: TimeInterval) -> String? {
        guard let startedAt else {
            guard isLoading else { return nil }
            startedAt = now
            sampledAt = now
            preparing = 0
            sending = 0
            return nil
        }
        let sample = min(now - sampledAt, Self.longestSample)
        sampledAt = now
        if supply == .preparing { preparing += sample }
        if supply == .sending { sending += sample }
        guard !isLoading else { return nil }
        self.startedAt = nil
        guard now - startedAt >= 0.5 else { return nil }
        return String(format: "loading for %.0f s (preparing %.0f, sending %.0f)", now - startedAt, preparing, sending)
    }
}
