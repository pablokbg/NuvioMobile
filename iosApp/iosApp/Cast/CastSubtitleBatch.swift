import Foundation

struct CastSubtitleBatch {
    static let everything = 0...Int64.max

    let cues: [CastSubtitleCue]
    let covered: ClosedRange<Int64>

    static func covered(pending: [Int64], around positionMs: Int64) -> ClosedRange<Int64> {
        let end = pending.filter { $0 > positionMs }.min() ?? .max
        let start = pending.filter { $0 <= positionMs }.max() ?? 0
        return start...end
    }
}
