import Foundation

final class CastSessionGate {
    private let endSession: (Bool) -> Void
    private(set) var isSuspended = false
    private var pendingStop: Bool?

    init(end: @escaping (Bool) -> Void) {
        endSession = end
    }

    var isClosing: Bool { pendingStop != nil }

    func start(_ startSession: () -> Bool) -> Bool { !isSuspended && startSession() }

    func end(stopCasting: Bool) {
        guard isSuspended else {
            endSession(stopCasting)
            return
        }
        if pendingStop == nil { CastDiary.note("NuvioCast: closing the session when the network returns") }
        pendingStop = stopCasting || pendingStop == true
    }

    func keep() { pendingStop = nil }

    func suspended() { isSuspended = true }

    func resumed() -> Bool {
        isSuspended = false
        guard let stopCasting = pendingStop else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingStop != nil else { return }
            self.pendingStop = nil
            self.end(stopCasting: stopCasting)
        }
        return true
    }

    func ended() {
        isSuspended = false
        pendingStop = nil
    }
}
