import AVFoundation

enum VideoRouteSession {
    private(set) static var prefersLocalOutput = false

    static var policy: AVAudioSession.RouteSharingPolicy { prefersLocalOutput ? .default : .longFormVideo }

    static func prepareForReceiver() {
        prefersLocalOutput = false
        guard !AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers) else { return }
        apply(activates: true)
    }

    static func keepLocalIfRouted() {
        guard !prefersLocalOutput, AirPlayRoutePicker.activeRouteName != nil else { return }
        prefersLocalOutput = true
        apply(activates: false)
    }

    private static func apply(activates: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, policy: policy, options: [])
            if activates { try session.setActive(true) }
        } catch {
            NSLog("NuvioAirPlay: route selection unavailable: %@", error.localizedDescription)
        }
    }
}
