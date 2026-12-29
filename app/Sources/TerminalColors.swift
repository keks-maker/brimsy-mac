import Foundation

/// Die Grundfarben, die Rex dem Block gegeben hat (`set_theme`), wie sie im
/// Datenstrom ankommen. Alles darin kann fehlen.
struct RexTheme: Equatable {
    var foreground: UInt32?, background: UInt32?, cursor: UInt32?
    /// Geänderte Einträge der 256er-Palette.
    var palette: [Int: UInt32] = [:]
    var dark: Bool?

    init(foreground: UInt32? = nil, background: UInt32? = nil, cursor: UInt32? = nil,
         palette: [Int: UInt32] = [:], dark: Bool? = nil) {
        (self.foreground, self.background, self.cursor) = (foreground, background, cursor)
        (self.palette, self.dark) = (palette, dark)
    }

    init(message: [String: AnyHashable]) {
        let text = { (key: String) in message[key] as? String }
        foreground = text("foreground").flatMap(Self.color)
        background = text("background").flatMap(Self.color)
        cursor = text("cursor").flatMap(Self.color)
        for entry in (message["palette"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            let parts = entry.split(separator: "=")
            guard parts.count == 2, let i = Int(parts[0]), (0..<256).contains(i), let c = Self.color(String(parts[1])) else { continue }
            palette[i] = c
        }
        dark = text("scheme") == "dark" ? true : text("scheme") == "light" ? false : nil
    }

    /// `RRGGBB` oder `#RRGGBB`.
    static func color(_ hex: String) -> UInt32? {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        return digits.count == 6 ? UInt32(digits, radix: 16) : nil
    }
}

/// Womit das Terminal in der Notch gezeichnet wird, als `0xRRGGBB`.
struct TerminalColors: Equatable {
    var background: UInt32, foreground: UInt32, cursor: UInt32, selection: UInt32
    /// Die 16 ANSI-Farben. Die Farben ab 16 sind die üblichen (xterm), was
    /// Rex daran ändert, bringt das Abbild mit.
    var ansi: [UInt32]
    var dark: Bool

    /// Regel: Grund und Schrift passen immer zu dem, was der Block seinen
    /// Programmen meldet, nicht zum Mac. Was Rex nennt, gilt; ohne Angabe
    /// hören die Programme „dunkel“.
    static func choose(theme: RexTheme?) -> TerminalColors {
        let dark = theme?.dark ?? theme?.background.map(isDark) ?? true
        var c = dark ? standardDark : standardLight
        c.background = theme?.background ?? c.background
        c.foreground = theme?.foreground ?? c.foreground
        c.cursor = theme?.cursor ?? theme?.foreground ?? c.cursor
        if theme?.background != nil, !dark { c.selection = mix(c.background, 0x2E6BD9, 0.3) }
        for (i, color) in theme?.palette ?? [:] where i < 16 { c.ansi[i] = color }
        return c
    }

    /// So entscheidet Rex ohne Schema, ob ein Grund dunkel ist (gemessen:
    /// gewichtete Helligkeit, 0x808080 noch dunkel, 0x838383 hell).
    static func isDark(_ c: UInt32) -> Bool {
        299 * (c >> 16 & 255) + 587 * (c >> 8 & 255) + 114 * (c & 255) <= 128_500
    }

    /// Rex' eingebaute 16 ANSI-Farben.
    static let builtIn: [UInt32] = [0x1D1F21, 0xCC6666, 0xB5BD68, 0xF0C674, 0x81A2BE, 0xB294BB, 0x8ABEB7, 0xC5C8C6,
                                    0x666666, 0xD54E53, 0xB9CA4A, 0xE7C547, 0x7AA6DA, 0xC397D8, 0x70C0B1, 0xEAEAEA]

    static let standardDark = TerminalColors(
        background: 0x000000, foreground: 0xE0E0E0, cursor: 0xCCCCCC, selection: 0x2E6BD9, ansi: builtIn, dark: true)

    /// Nur wenn der Block „hell“ meldet, ohne Grund oder Schrift zu nennen.
    static let standardLight = TerminalColors(
        background: 0xFAFAFA, foreground: 0x1D1D1F, cursor: 0x3A3A3C, selection: 0xB9D3FA, ansi: builtIn, dark: false)

    static func mix(_ a: UInt32, _ b: UInt32, _ part: Double) -> UInt32 {
        [16, 8, 0].reduce(0) { sum, shift in
            let x = Double(a >> shift & 255), y = Double(b >> shift & 255)
            return sum | UInt32((x + (y - x) * part).rounded()) << shift
        }
    }

    /// Relative Helligkeit nach WCAG.
    static func luminance(_ c: UInt32) -> Double {
        zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
            let v = Double(c >> part.0 & 255) / 255
            return sum + part.1 * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
        }
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
