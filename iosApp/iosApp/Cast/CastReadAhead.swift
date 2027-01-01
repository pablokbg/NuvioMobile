import Foundation

enum CastReadAhead {
    private static let nearSeconds: TimeInterval = 14
    private static let nearBytes = 70_000_000
    private static let farSeconds: TimeInterval = 60
    private static let farBytes = 40_000_000

    static func allows(seconds: TimeInterval, bytes: Int) -> Bool {
        if seconds <= nearSeconds { return bytes < nearBytes }
        return seconds <= farSeconds && bytes < farBytes
    }
}
