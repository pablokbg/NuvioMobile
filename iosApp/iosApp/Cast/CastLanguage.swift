import Foundation

enum CastLanguage {
    static func normalized(_ value: String?) -> String? {
        guard let code = value?.lowercased().split(whereSeparator: { "-_".contains($0) }).first,
              !["und", "mul", "zxx", "mis"].contains(code) else { return nil }
        return Locale.LanguageCode(String(code)).identifier(.alpha2) ?? String(code)
    }
}
