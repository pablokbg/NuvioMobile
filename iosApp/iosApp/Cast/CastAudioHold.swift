final class CastAudioHold {
    private static var holders = 0
    static var isActive: Bool { holders > 0 }

    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            Self.holders += isHeld ? 1 : -1
        }
    }

    deinit { if isHeld { Self.holders -= 1 } }
}
