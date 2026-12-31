import Foundation

struct CastReceiverMemory {
    private static let keptMs: Int64 = 10_000
    private static let comfortableBytes = 12_000_000

    private var pieces: [Int: Int] = [:]

    mutating func reset() { pieces = [:] }

    mutating func hold(_ index: Int, bytes: Int) { pieces[index] = bytes }

    func needsReload(plan: HLSSegmentPlan, delivered: Int, from positionMs: Int64, to targetMs: Int64) -> Bool {
        if targetMs >= positionMs, targetMs < plan.milliseconds(of: delivered).end { return false }
        let bytes = pieces.reduce(0) { total, piece in
            plan.milliseconds(of: piece.key).end > positionMs - Self.keptMs ? total + piece.value : total
        }
        return bytes > Self.comfortableBytes
    }
}
