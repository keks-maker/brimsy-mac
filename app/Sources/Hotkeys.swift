import AppKit
import Carbon.HIToolbox

/// Ein Tastenkürzel, wie die Brücke es speichert ("Ctrl+Alt+N"): Ctrl ist die
/// Control-, Alt die Wahl- und Win die Befehlstaste.
struct KeyChord: Equatable {
    var mods: UInt32
    var code: UInt32

    static let names: [(String, Int)] = {
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I,
                       kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
                       kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let pad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
                   kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        let function = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        var all: [(String, Int)] = zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", letters).map { (String($0), $1) }
        all += digits.enumerated().map { ("\($0.offset)", $0.element) }
        all += pad.enumerated().map { ("Num\($0.offset)", $0.element) }
        all += function.enumerated().map { ("F\($0.offset + 1)", $0.element) }
        all += [("Space", kVK_Space), ("PageUp", kVK_PageUp), ("PageDown", kVK_PageDown), ("End", kVK_End), ("Home", kVK_Home),
                ("Left", kVK_LeftArrow), ("Up", kVK_UpArrow), ("Right", kVK_RightArrow), ("Down", kVK_DownArrow),
                ("Insert", kVK_Help), ("Delete", kVK_ForwardDelete), ("Num*", kVK_ANSI_KeypadMultiply),
                ("NumPlus", kVK_ANSI_KeypadPlus), ("Num-", kVK_ANSI_KeypadMinus), ("Num/", kVK_ANSI_KeypadDivide)]
        return all
    }()

    private static let modNames: [(String, Int, String, NSEvent.ModifierFlags)] = [
        ("Ctrl", controlKey, "⌃", .control), ("Alt", optionKey, "⌥", .option),
        ("Shift", shiftKey, "⇧", .shift), ("Win", cmdKey, "⌘", .command)]

    init?(_ text: String) {
        var parts = text.split(separator: "+").map(String.init)
        guard let key = parts.popLast(),
              let code = Self.names.first(where: { $0.0.caseInsensitiveCompare(key) == .orderedSame })?.1 else { return nil }
        var mods = 0
        for p in parts {
            guard let m = Self.modNames.first(where: { $0.0 == p }) else { return nil }
            mods |= m.1
        }
        self.mods = UInt32(mods)
        self.code = UInt32(code)
    }

    /// Ein Tastendruck als Text der Brücke, ohne Urteil, ob er taugt.
    static func text(code: Int, flags: NSEvent.ModifierFlags) -> String? {
        guard let key = names.first(where: { $0.1 == code })?.0 else { return nil }
        return (modNames.filter { flags.contains($0.3) }.map(\.0) + [key]).joined(separator: "+")
    }

    /// Für die Anzeige: "⌃⌥N".
    static func symbols(_ text: String) -> String {
        var parts = text.split(separator: "+").map(String.init)
        let key = parts.popLast() ?? ""
        let arrows = ["Left": "←", "Right": "→", "Up": "↑", "Down": "↓", "Delete": "⌦"]
        return parts.compactMap { p in modNames.first { $0.0 == p }?.2 }.joined() + (arrows[key] ?? key)
    }
}

/// Globale Tastenkürzel über Carbon: ohne Bedienungshilfen, nur die belegten.
final class Hotkeys {
    var onAction: (String) -> Void = { _ in }
    /// Aktionen, deren Kürzel schon einem anderen Programm gehört.
    private(set) var taken: Set<String> = []
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: String] = [:]
    private var handler: EventHandlerRef?
    private var current: [String: String] = [:]

    func set(_ shortcuts: [String: String]) {
        guard shortcuts != current else { return }
        current = shortcuts
        register()
    }

    /// Während ein Kürzel aufgenommen wird, gilt keines.
    func pause(_ on: Bool) {
        if on { unregister() } else { register() }
    }

    private func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    private func register() {
        unregister()
        taken = []
        if current.isEmpty { return }
        install()
        for (n, entry) in current.sorted(by: { $0.key < $1.key }).enumerated() {
            guard let chord = KeyChord(entry.value) else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4252_4D59, id: UInt32(n))
            if RegisterEventHotKey(chord.code, chord.mods, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
                actions[UInt32(n)] = entry.key
            } else {
                taken.insert(entry.key)
            }
        }
    }

    private func install() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let me = Unmanaged<Hotkeys>.fromOpaque(data!).takeUnretainedValue()
            if let action = me.actions[id.id] { me.onAction(action) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
