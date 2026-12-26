import Foundation

struct CastColor: Equatable {
    static let white = CastColor(argb: -1)
    static let black = CastColor(argb: Int32(bitPattern: 0xFF00_0000))

    let red: Int
    let green: Int
    let blue: Int
    let alpha: Double

    init(argb: Int32) {
        let value = UInt32(bitPattern: argb)
        red = Int(value >> 16 & 0xFF)
        green = Int(value >> 8 & 0xFF)
        blue = Int(value & 0xFF)
        alpha = Double(value >> 24) / 255
    }

    var isVisible: Bool { alpha > 0 }

    var css: String {
        "rgba(\(red),\(green),\(blue),\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), alpha)))"
    }

    var ass: String {
        String(format: "&H%02X%02X%02X%02X", 255 - Int((alpha * 255).rounded()), blue, green, red)
    }
}

struct CastSubtitleStyle: Equatable {
    static let defaultSize = 18
    static let standard = CastSubtitleStyle(
        text: .white,
        background: CastColor(argb: 0),
        outline: .black,
        size: defaultSize,
        isBold: false,
        bottomOffset: 20
    )

    let text: CastColor
    let background: CastColor
    let outline: CastColor
    let size: Int
    let isBold: Bool
    let bottomOffset: Int

    init(text: CastColor, background: CastColor, outline: CastColor, size: Int, isBold: Bool, bottomOffset: Int) {
        self.text = text
        self.background = background
        self.outline = outline
        self.size = size
        self.isBold = isBold
        self.bottomOffset = bottomOffset
    }

    init(_ text: Int32, _ background: Int32, _ outline: Int32, _ size: Int32, _ isBold: Bool, _ bottomOffset: Int32) {
        self.init(
            text: CastColor(argb: text),
            background: CastColor(argb: background),
            outline: CastColor(argb: outline),
            size: Int(size),
            isBold: isBold,
            bottomOffset: Int(bottomOffset)
        )
    }

    var scale: Double { Double(size) / Double(Self.defaultSize) }

    var css: String {
        [
            "color: \(text.css);",
            "background-color: \(background.css);",
            "font-size: \(Int((scale * 100).rounded()))%;",
            "font-weight: \(isBold ? "bold" : "normal");",
        ].joined(separator: " ")
    }
}
