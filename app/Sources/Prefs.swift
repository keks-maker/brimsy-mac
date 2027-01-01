import Foundation

/// Was nur den Mac betrifft.
struct MacPrefs: Codable, Equatable {
    /// "primary" oder die Kennung des gewählten Monitors.
    var monitor = "primary"
    /// Termine aus dem Kalender zeigen (fragt beim Einschalten).
    var calendar = false
    /// Musik und Spotify per AppleScript steuern, wenn der Adapter nicht geht.
    var musicControl = false
    /// Kopien mitlesen; macOS kann dabei nachfragen, deshalb erst auf Wunsch.
    var clipboard = false
    /// Neue Bildschirmfotos melden; für die meisten Ordner fragt macOS.
    var screenshots = false
    /// Der Ordner der Fotos, nach dem macOS schon gefragt hat.
    var screenshotFolder: String?
    /// Ladezustand von Logitech-Geräten über Bluetooth erfragen; macOS fragt
    /// dann nach der Berechtigung, deshalb erst auf Wunsch.
    var deviceCharging = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        monitor = try c.decodeIfPresent(String.self, forKey: .monitor) ?? "primary"
        calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar) ?? false
        musicControl = try c.decodeIfPresent(Bool.self, forKey: .musicControl) ?? false
        clipboard = try c.decodeIfPresent(Bool.self, forKey: .clipboard) ?? false
        screenshots = try c.decodeIfPresent(Bool.self, forKey: .screenshots) ?? false
        screenshotFolder = try c.decodeIfPresent(String.self, forKey: .screenshotFolder)
        deviceCharging = try c.decodeIfPresent(Bool.self, forKey: .deviceCharging) ?? false
    }

    static var directory: URL {
        let env = ProcessInfo.processInfo.environment["BRIMSY_HOME"] ?? ""
        return env.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Brimsy")
            : URL(fileURLWithPath: env)
    }

    static var url: URL { directory.appendingPathComponent("mac.json") }

    static func load() -> MacPrefs { load(from: url) }

    /// Eine beschädigte Datei wird beiseitegelegt, nie überschrieben.
    static func load(from url: URL) -> MacPrefs {
        guard let data = try? Data(contentsOf: url) else { return MacPrefs() }
        if let prefs = try? JSONDecoder().decode(MacPrefs.self, from: data) { return prefs }
        let aside = url.appendingPathExtension("defekt-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: aside)
        return MacPrefs()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// "Zurücksetzen" und "Rückgängig" auf der Figurenseite eines Helfers.
enum HelperMascot {
    /// `now`, mit der Figur von `id` wie in `before`; die der anderen Helfer
    /// bleiben, wie sie jetzt sind. Ohne Eintrag in `before`: keine eigene.
    static func settings(_ now: [String: Any], helper id: String, like before: [String: Any]) -> [String: Any] {
        var out = now
        var mascots = now["agent_mascots"] as? [String: Any] ?? [:]
        mascots[id] = (before["agent_mascots"] as? [String: Any])?[id]
        out["agent_mascots"] = mascots
        return out
    }
}
