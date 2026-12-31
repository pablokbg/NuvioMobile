import UIKit

final class BackgroundGrace {
    private static let shortestTime: TimeInterval = 10

    private var task = UIBackgroundTaskIdentifier.invalid

    deinit { release() }

    func hold() {
        guard task == .invalid, !isRunningOut else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Nuvio cast") { [weak self] in
            CastDiary.note("CastPulse: background time over")
            self?.release()
        }
    }

    func release() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }

    private var isRunningOut: Bool {
        CastPulse.isInBackground && UIApplication.shared.backgroundTimeRemaining < Self.shortestTime
    }
}
