import AVFoundation
import Network
import UIKit

final class CastPulse {
    static let shared = CastPulse()

    private static let interval: TimeInterval = 5
    private static let reportInterval: TimeInterval = 60
    private static let longestGap: TimeInterval = 10
    private static let unlimited: TimeInterval = 100_000

    private let contactLock = NSLock()
    private var contactAt: TimeInterval?
    private var currentSupply = CastSupply.idle
    private var owners: [ObjectIdentifier: () -> Void] = [:]
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var monitor: NWPathMonitor?
    private var beatAt: TimeInterval = 0
    private var reportAt: TimeInterval = 0
    private var wifiLostAt: TimeInterval?
    private var isLimited = false

    var hasWifi: Bool { wifiLostAt == nil }

    var supply: CastSupply {
        get { contactLock.withLock { currentSupply } }
        set { contactLock.withLock { currentSupply = newValue } }
    }

    static var isInBackground: Bool { UIApplication.shared.applicationState == .background }

    func start(_ owner: AnyObject, revive: @escaping () -> Void = {}) {
        owners[ObjectIdentifier(owner)] = revive
        guard timer == nil else { return }
        beatAt = CastRecovery.now
        reportAt = beatAt
        isLimited = false
        observe()
        watchWifi()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.beat() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop(_ owner: AnyObject) {
        guard owners.removeValue(forKey: ObjectIdentifier(owner)) != nil, owners.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        monitor?.cancel()
        monitor = nil
        wifiLostAt = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    func contacted() {
        contactLock.lock()
        contactAt = CastRecovery.now
        contactLock.unlock()
    }

    func wasContacted(within limit: TimeInterval) -> Bool { sinceContact.map { $0 < limit } ?? false }

    private var sinceContact: TimeInterval? {
        contactLock.lock()
        defer { contactLock.unlock() }
        return contactAt.map { CastRecovery.now - $0 }
    }

    private func beat() {
        let now = CastRecovery.now
        if now - beatAt > Self.longestGap { CastDiary.note("CastPulse: frozen for %.0f s", now - beatAt) }
        beatAt = now
        checkBackgroundTime()
        guard now - reportAt >= Self.reportInterval else { return }
        reportAt = now
        report()
    }

    private func checkBackgroundTime() {
        let remaining = UIApplication.shared.backgroundTimeRemaining
        guard Self.isInBackground, remaining < Self.unlimited else {
            if isLimited { CastDiary.note("CastPulse: background time restored") }
            isLimited = false
            return
        }
        if !isLimited { CastDiary.note("CastPulse: background time limited (%.0f s)", remaining) }
        isLimited = true
        owners.values.forEach { $0() }
    }

    private func report() {
        let session = AVAudioSession.sharedInstance()
        CastDiary.note(
            "CastPulse: alive (background %d, limited %d, wifi %d, other audio %d, saver %d, contact %.0f s)",
            Self.isInBackground ? 1 : 0,
            isLimited ? 1 : 0,
            hasWifi ? 1 : 0,
            session.isOtherAudioPlaying ? 1 : 0,
            ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0,
            sinceContact ?? -1
        )
    }

    private func watchWifi() {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in self?.wifiChanged(isAvailable: path.status == .satisfied) }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func wifiChanged(isAvailable: Bool) {
        if !isAvailable, wifiLostAt == nil {
            wifiLostAt = CastRecovery.now
            CastDiary.note("CastPulse: wifi lost")
        } else if isAvailable, let lostAt = wifiLostAt {
            wifiLostAt = nil
            CastDiary.note("CastPulse: wifi back after %.0f s", CastRecovery.now - lostAt)
        }
    }

    private func observe() {
        let notes: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "background"),
            (UIApplication.willEnterForegroundNotification, "foreground"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "device locked"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "device unlocked"),
        ]
        observers = notes.map { name, text in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                CastDiary.note("CastPulse: %@", text)
            }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let isStart = type == AVAudioSession.InterruptionType.began.rawValue
            CastDiary.note("CastPulse: audio interruption %@", isStart ? "began" : "ended")
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue)
            CastDiary.note("CastPulse: audio route %@ (reason %ld)", ports.joined(separator: "+"), Int(reason))
        })
    }
}
