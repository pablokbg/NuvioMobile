import Foundation

enum CastDiary {
    private static let limit = 65_536
    private static let queue = DispatchQueue(label: "com.nuvio.cast.diary", qos: .utility)
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("cast-diary.txt")

    static func note(_ format: String, _ arguments: CVarArg...) {
        let text = String(format: format, arguments: arguments)
        let date = Date()
        NSLog("%@", text)
        queue.async {
            guard let file else { return }
            write("\(date.formatted(.iso8601)) \(text)\n", to: file, limit: limit)
        }
    }

    static func write(_ line: String, to file: URL, limit: Int) {
        var data = (try? Data(contentsOf: file)) ?? Data()
        data.append(Data(line.utf8))
        if data.count > limit {
            data = data.suffix(limit / 2)
            if let end = data.firstIndex(of: 0x0A) { data = data[data.index(after: end)...] }
        }
        try? data.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
    }
}
