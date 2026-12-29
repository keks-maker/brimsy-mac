/// Nur im Testbau (`BRIMSY_UPDATE_TEST`), nie in einem Release: schreibt mit,
/// was beim Aktualisieren geschieht, und „klickt“ auf Aktualisieren, sobald
/// die Suche der Brücke etwas gefunden hat (`tools/update-test.sh`).
#if BRIMSY_UPDATE_TEST
import AppKit

enum UpdateTest {
    static var engine: Engine?
    private static let path = ProcessInfo.processInfo.environment["BRIMSY_UPDATE_TEST_LOG"] ?? ""

    /// Sparkle startet die neue Fassung ohne unsere Umgebung: Sie steht darum
    /// in der Info.plist der Testfassungen. Ohne sie wird nicht gestartet, sonst
    /// träfe die Kopie die echten Daten.
    static func environment() {
        guard let env = Bundle.main.object(forInfoDictionaryKey: "BrimsyTestEnvironment") as? [String: String] else { exit(1) }
        for (key, value) in env { setenv(key, value, 1) }
    }

    static func log(_ line: String) {
        guard !path.isEmpty else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data((line + "\n").utf8))
        try? file.close()
    }

    /// Liegt neben dem Protokoll die Datei `skip`, ist die neue Version von
    /// früher als übersprungen gemerkt.
    static func seed() {
        let mark = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("skip").path
        guard FileManager.default.fileExists(atPath: mark) else { return }
        UserDefaults.standard.set("3", forKey: "SUSkippedVersion")
        log("seeded \(UserDefaults.standard.string(forKey: "SUSkippedVersion") ?? "-")")
    }

    static func start(_ updater: Updater) {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        log("start \(Updater.version) (\(build)) pid \(getpid()) possible \(Updater.possible)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            let settings = engine?.state()["settings"] as? [String: Any] ?? [:]
            log("peek \(engine?.probe()["peek"] ?? "")")
            log("kept scale \(settings["scale"] ?? "") tint \(settings["mascot_tint"] ?? "") tasks \(tasks())")
        }
    }

    private static func tasks() -> Int {
        let home = ProcessInfo.processInfo.environment["BRIMSY_HOME"] ?? ""
        let data = (try? Data(contentsOf: URL(fileURLWithPath: home + "/data.json"))) ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((json?["todo"] as? [String: Any])?["tasks"] as? [Any])?.count ?? -1
    }

    /// Liegt nach einem Fehlschlag die Datei da (das Skript hat einen neuen
    /// Feed hingelegt), wird wie mit „Jetzt suchen“ erneut gefragt.
    static func failed(_ updater: Updater) {
        guard let go = ProcessInfo.processInfo.environment["BRIMSY_UPDATE_TEST_RETRY"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard FileManager.default.fileExists(atPath: go) else { return failed(updater) }
            try? FileManager.default.removeItem(atPath: go)
            updater.check(manual: true)
        }
    }

    static func found(_ updater: Updater, _ status: String) {
        guard status == "newer", ProcessInfo.processInfo.environment["BRIMSY_UPDATE_TEST_INSTALL"] != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { engine?.command(["cmd": "update_install"]) }
    }
}
#endif
