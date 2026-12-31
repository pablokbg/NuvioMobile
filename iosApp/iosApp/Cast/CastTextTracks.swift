import Foundation

enum CastTextTracks {
    static func selection(_ tracks: [NSNumber], active: [NSNumber], slot: Int?) -> [NSNumber]? {
        let shown = active.filter(tracks.contains)
        guard let slot else { return shown.isEmpty ? nil : [] }
        guard tracks.indices.contains(slot), shown != [tracks[slot]] else { return nil }
        return [tracks[slot]]
    }
}
