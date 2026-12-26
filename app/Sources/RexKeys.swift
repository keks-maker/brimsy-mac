import AppKit

/// Übersetzt Tasten des Macs in die Ereignisse, die Rex versteht. Wie die
/// Taste im Terminal ankommt (normal, Kitty-Protokoll …), entscheidet Rex.
enum RexKeys {
    /// macOS-Tastencodes nach `KeyboardEvent.code`; die Lage, nicht die Sprache.
    static let codes: [UInt16: String] = [
        0: "key_a", 11: "key_b", 8: "key_c", 2: "key_d", 14: "key_e", 3: "key_f", 5: "key_g", 4: "key_h",
        34: "key_i", 38: "key_j", 40: "key_k", 37: "key_l", 46: "key_m", 45: "key_n", 31: "key_o",
        35: "key_p", 12: "key_q", 15: "key_r", 1: "key_s", 17: "key_t", 32: "key_u", 9: "key_v",
        13: "key_w", 7: "key_x", 16: "key_y", 6: "key_z",
        29: "digit_0", 18: "digit_1", 19: "digit_2", 20: "digit_3", 21: "digit_4", 23: "digit_5",
        22: "digit_6", 26: "digit_7", 28: "digit_8", 25: "digit_9",
        27: "minus", 24: "equal", 33: "bracket_left", 30: "bracket_right", 42: "backslash", 41: "semicolon",
        39: "quote", 43: "comma", 47: "period", 44: "slash", 50: "backquote", 10: "intl_backslash",
        36: "enter", 48: "tab", 49: "space", 51: "backspace", 53: "escape", 117: "delete",
        115: "home", 119: "end", 116: "page_up", 121: "page_down", 114: "insert",
        123: "arrow_left", 124: "arrow_right", 125: "arrow_down", 126: "arrow_up",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9",
        109: "f10", 103: "f11", 111: "f12",
        65: "numpad_decimal", 67: "numpad_multiply", 69: "numpad_add", 75: "numpad_divide",
        76: "numpad_enter", 78: "numpad_subtract", 81: "numpad_equal", 82: "numpad_0", 83: "numpad_1",
        84: "numpad_2", 85: "numpad_3", 86: "numpad_4", 87: "numpad_5", 88: "numpad_6", 89: "numpad_7",
        91: "numpad_8", 92: "numpad_9",
    ]

    /// Tasten ohne Text: sie gehen nie durch die Texteingabe.
    private static let silent: Set<String> = [
        "enter", "numpad_enter", "tab", "backspace", "escape", "delete", "home", "end", "page_up", "page_down",
        "insert", "arrow_left", "arrow_right", "arrow_down", "arrow_up", "f1", "f2", "f3", "f4", "f5", "f6",
        "f7", "f8", "f9", "f10", "f11", "f12",
    ]

    /// `true`: gleich schicken; `false`: erst durch die Texteingabe des Macs
    /// (Tottasten, Belegung, Option).
    static func direct(code: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        if composing { return false }
        return flags.contains(.control) || silent.contains(codes[code] ?? "")
    }

    static func mods(_ flags: NSEvent.ModifierFlags) -> [String] {
        [(NSEvent.ModifierFlags.shift, "shift"), (.control, "ctrl"), (.option, "alt"), (.command, "super")]
            .filter { flags.contains($0.0) }.map(\.1)
    }

    /// Ein `key`-Ereignis. `text`: was die Taste schreibt (leer bei Pfeilen und
    /// Strg); `plain`: ihr Zeichen ohne Zusatztasten in der jetzigen Belegung.
    static func event(code: UInt16, flags: NSEvent.ModifierFlags, text: String, plain: String, repeated: Bool) -> [String: Any] {
        let name = codes[code] ?? "unidentified"
        // Steuerzeichen und die Ersatzzeichen der Funktionstasten sind kein Text.
        let clean = text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7f && !(0xf700...0xf8ff).contains($0.value) }
        let typed = silent.contains(name) || !clean ? "" : text
        let cp = silent.contains(name) ? 0 : Int(plain.unicodeScalars.first?.value ?? 0)
        // Zusatztasten, die die Belegung für den Text verbraucht hat (@ = Option+L).
        var used: [String] = []
        if !typed.isEmpty, !flags.contains(.control) {
            if flags.contains(.option), typed != plain { used.append("alt") }
            if flags.contains(.shift) { used.append("shift") }
        }
        used.sort { order($0) < order($1) }
        return ["key": name, "mods": mods(flags).joined(separator: "+"), "consumed_mods": used.joined(separator: "+"),
                "text": typed, "unshifted_codepoint": cp, "composing": false,
                "action": repeated ? "repeat" : "press"]
    }

    private static func order(_ m: String) -> Int { ["shift", "ctrl", "alt", "super"].firstIndex(of: m) ?? 9 }

    /// Cmd-Kürzel: nur Einfügen und Kopieren, alles andere bleibt beim Mac.
    enum Command { case paste, copy }
    static func command(_ characters: String, flags: NSEvent.ModifierFlags) -> Command? {
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return nil }
        switch characters.lowercased() {
        case "v": return .paste
        case "c": return .copy
        default: return nil
        }
    }

    /// Schriftgröße: Cmd+Plus (auch Cmd+= und Ziffernblock), Cmd+Minus, Cmd+0.
    /// Nach dem Zeichen, damit deutsche und US-Belegung gleich wirken.
    enum Zoom { case bigger, smaller, reset }
    static func zoom(_ characters: String, flags: NSEvent.ModifierFlags) -> Zoom? {
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return nil }
        switch characters {
        case "+", "=": return .bigger
        case "-", "_": return .smaller
        case "0": return .reset
        default: return nil
        }
    }

    /// Grenzen der Schrift in Punkten.
    static let sizes: ClosedRange<CGFloat> = 9...24

    /// Der neue Unterschied zur Größe aus Rex (`base`); an der Grenze bleibt er,
    /// wie er war.
    static func zoomed(_ delta: Int, _ step: Zoom, base: CGFloat) -> Int {
        if step == .reset { return 0 }
        let now = size(base: base, delta: delta)
        let next = min(max(now + (step == .bigger ? 1 : -1), sizes.lowerBound), sizes.upperBound)
        return next == now ? delta : Int(next - base)
    }

    static func size(base: CGFloat, delta: Int) -> CGFloat {
        min(max(base + CGFloat(delta), sizes.lowerBound), sizes.upperBound)
    }

    /// Zeilenenden, wie ein Terminal sie beim Einfügen erwartet.
    static func pasted(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
    }
}
