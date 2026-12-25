import AVFoundation
import AVKit
import UIKit

final class AirPlayRoutePicker: NSObject, AVRoutePickerViewDelegate {
    private var pickerView: AVRoutePickerView?
    private var completion: ((Bool) -> Void)?
    private var didPresent = false
    private var routeDetector: AVRouteDetector?

    static var activeRouteName: String? {
        AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName
    }

    func present(completion: @escaping (Bool) -> Void) {
        cancel()
        guard let window = Self.activeWindow() else {
            completion(false)
            return
        }
        let view = AVRoutePickerView(frame: CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1))
        view.prioritizesVideoDevices = true
        view.delegate = self
        view.alpha = 0.02
        window.addSubview(view)
        view.layoutIfNeeded()
        pickerView = view
        self.completion = completion
        let detector = AVRouteDetector()
        detector.isRouteDetectionEnabled = true
        routeDetector = detector
        guard let button = Self.firstButton(in: view) else {
            finish(false)
            return
        }
        button.sendActions(for: .touchUpInside)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak view] in
            guard let self, let view, self.pickerView === view, !self.didPresent || self.isListMissing else { return }
            self.finish(false)
        }
    }

    func cancel() {
        routeDetector?.isRouteDetectionEnabled = false
        routeDetector = nil
        pickerView?.removeFromSuperview()
        pickerView = nil
        completion = nil
        didPresent = false
    }

    func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        didPresent = true
    }

    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        finish(true)
    }

    private var isListMissing: Bool {
        UIApplication.shared.applicationState == .active
            && pickerView?.window?.rootViewController?.presentedViewController == nil
            && routeDetector?.multipleRoutesDetected != true
    }

    private func finish(_ presented: Bool) {
        let callback = completion
        cancel()
        callback?(presented)
    }

    private static func firstButton(in view: UIView) -> UIButton? {
        for subview in view.subviews {
            if let button = subview as? UIButton ?? firstButton(in: subview) { return button }
        }
        return nil
    }

    private static func activeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first { !$0.isHidden }
    }
}
