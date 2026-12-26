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

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        monitor = try c.decodeIfPresent(String.self, forKey: .monitor) ?? "primary"
        calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar) ?? false
        musicControl = try c.decodeIfPresent(Bool.self, forKey: .musicControl) ?? false
        clipboard = try c.decodeIfPresent(Bool.self, forKey: .clipboard) ?? false
    }

    static var directory: URL {
        let env = ProcessInfo.processInfo.environment["BRIMSY_HOME"] ?? ""
        return env.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Brimsy")
            : URL(fileURLWithPath: env)
    }

    static var url: URL { directory.appendingPathComponent("mac.json") }

    static func load() -> MacPrefs {
        (try? JSONDecoder().decode(MacPrefs.self, from: Data(contentsOf: url))) ?? MacPrefs()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }
}
