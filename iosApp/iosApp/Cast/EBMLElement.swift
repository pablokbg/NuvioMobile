import Foundation

struct EBMLElement {
    let id: UInt32
    let start: Int
    let end: Int
    let isTruncated: Bool

    static func read(_ bytes: [UInt8], at offset: Int, limit: Int) -> EBMLElement? {
        guard let id = number(bytes, at: offset, limit: limit, keepsMarker: true), id.length <= 4,
              let size = number(bytes, at: offset + id.length, limit: limit, keepsMarker: false) else { return nil }
        let start = offset + id.length + size.length
        let isUnknown = size.value == (UInt64(1) << (7 * size.length)) - 1
        let length = isUnknown ? UInt64(limit) : size.value
        let isTruncated = length > UInt64(max(0, limit - start))
        return EBMLElement(
            id: UInt32(id.value),
            start: start,
            end: isTruncated ? limit : start + Int(length),
            isTruncated: isTruncated
        )
    }

    static func children(_ bytes: [UInt8], from start: Int, to end: Int) -> [EBMLElement] {
        var elements: [EBMLElement] = []
        var offset = start
        while offset < end, let element = read(bytes, at: offset, limit: end) {
            elements.append(element)
            offset = element.end
        }
        return elements
    }

    static func number(
        _ bytes: [UInt8],
        at offset: Int,
        limit: Int,
        keepsMarker: Bool
    ) -> (value: UInt64, length: Int)? {
        guard offset >= 0, offset < limit, limit <= bytes.count, bytes[offset] != 0 else { return nil }
        let length = bytes[offset].leadingZeroBitCount + 1
        guard offset + length <= limit else { return nil }
        let first = keepsMarker ? bytes[offset] : bytes[offset] & UInt8((1 << (8 - length)) - 1)
        let value = bytes[(offset + 1)..<(offset + length)].reduce(UInt64(first)) { $0 << 8 | UInt64($1) }
        return (value, length)
    }

    func children(_ bytes: [UInt8]) -> [EBMLElement] { Self.children(bytes, from: start, to: end) }

    func unsigned(_ bytes: [UInt8]) -> UInt64? {
        guard !isTruncated, end - start <= 8 else { return nil }
        return bytes[start..<end].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    func string(_ bytes: [UInt8]) -> String {
        String(decoding: bytes[start..<end].prefix { $0 != 0 }, as: UTF8.self)
    }
}
