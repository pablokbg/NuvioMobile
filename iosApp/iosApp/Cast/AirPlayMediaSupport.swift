import AVFoundation
import Foundation

enum CastFailureCode: Int32 {
    case connection = 1
    case unsupported = 2
    case playback = 3
    case noVideo = 4
    case sourceRejected = 5
    case subtitles = 6
    case sourceTooSlow = 7
}

enum AirPlayMediaSupport {
    private static let unsupportedTypes: Set<String> = [
        "video/x-matroska", "video/webm", "application/dash+xml", "video/mp2t",
    ]
    private static let unsupportedExtensions: Set<String> = [
        "mkv", "webm", "avi", "wmv", "flv", "mpd", "ts", "m2ts", "vob", "ogm", "divx", "rmvb",
    ]
    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    static func playableURL(_ value: String, contentType: String) -> URL? {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !loopbackHosts.contains(host),
              !unsupportedTypes.contains(contentType.lowercased()),
              !unsupportedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    static func headers(_ json: String) -> [String: String] {
        guard let data = json.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return values.filter { $0.key.caseInsensitiveCompare("Range") != .orderedSame }
    }

    static func isFormatError(_ error: Error?) -> Bool {
        guard let error = error as NSError?, error.domain == AVFoundationErrorDomain else { return false }
        return [
            AVError.Code.fileFormatNotRecognized, .decoderNotFound, .failedToParse, .contentIsNotAuthorized,
            .decodeFailed, .noCompatibleAlternatesForExternalDisplay,
        ].contains { $0.rawValue == error.code }
    }
}
