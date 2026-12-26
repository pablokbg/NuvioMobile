struct AirPlayRouteAdoption {
    private var isDeclined = false
    private var hasLeftRoute = false

    mutating func reset() {
        isDeclined = false
        hasLeftRoute = false
    }

    mutating func decline() {
        isDeclined = true
        hasLeftRoute = false
    }

    mutating func shouldAdopt(route: String?, supportsVideo: Bool?) -> Bool {
        guard route != nil else {
            hasLeftRoute = true
            return false
        }
        return supportsVideo == true && (!isDeclined || hasLeftRoute)
    }
}
