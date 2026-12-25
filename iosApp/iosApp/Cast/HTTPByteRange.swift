import Foundation

struct HTTPByteRange: Equatable {
    let start: Int64
    let end: Int64

    var length: Int64 { end - start + 1 }
    var requestValue: String { "bytes=\(start)-\(end)" }

    enum Resolution: Equatable {
        case full
        case partial(HTTPByteRange)
        case unsatisfiable
    }

    static func resolve(_ header: String?, total: Int64) -> Resolution {
        guard let header = header?.trimmingCharacters(in: .whitespaces),
              header.lowercased().hasPrefix("bytes=") else { return .full }
        let spec = header.dropFirst(6)
        guard !spec.contains(",") else { return .full }
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return .full }
        if parts[0].isEmpty {
            guard let suffix = number(parts[1]) else { return .full }
            guard suffix > 0, total > 0 else { return .unsatisfiable }
            return .partial(HTTPByteRange(start: max(0, total - suffix), end: total - 1))
        }
        guard let start = number(parts[0]) else { return .full }
        var end = total - 1
        if !parts[1].isEmpty {
            guard let requested = number(parts[1]), requested >= start else { return .full }
            end = min(requested, end)
        }
        guard start < total else { return .unsatisfiable }
        return .partial(HTTPByteRange(start: start, end: end))
    }

    static func total(fromContentRange header: String?) -> Int64? {
        guard let value = header?.split(separator: "/").last else { return nil }
        return number(value)
    }

    private static func number(_ value: Substring) -> Int64? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(trimmed)
    }
}
