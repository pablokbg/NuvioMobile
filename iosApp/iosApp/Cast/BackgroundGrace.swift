import UIKit

final class BackgroundGrace {
    private var task = UIBackgroundTaskIdentifier.invalid

    deinit { release() }

    func hold() {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Nuvio cast") { [weak self] in self?.release() }
    }

    func release() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
