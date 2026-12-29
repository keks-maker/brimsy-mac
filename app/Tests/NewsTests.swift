import XCTest

final class NewsTests: XCTestCase {
    /// Wie in der Vorlage: steigt die Version, muss die Seite durchgesehen werden.
    func testTheNewsTalkAboutThisVersion() throws {
        let cargo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../upstream/Cargo.toml").standardized
        let line = try String(contentsOf: cargo, encoding: .utf8).split(separator: "\n").first { $0.hasPrefix("version = ") }
        let version = try XCTUnwrap(line?.split(separator: "\"").last.map(String.init))
        XCTAssertEqual(News.version, version, "neue Version: Kacheln und Listen durchsehen, dann hier die Nummer setzen")
    }

    /// Jedes Sprungziel gibt es, in beiden Sprachen des Fensters.
    func testEveryLinkOfTheNewsFindsItsRow() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-news-\(getpid())")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let before = ["BRIMSY_HOME", "CLAUDE_CONFIG_DIR", "CODEX_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
        for (name, _) in before { setenv(name, home.path, 1) }
        let offline = MacServices.offline
        MacServices.offline = true
        defer {
            MacServices.offline = offline
            for (name, value) in before { if let value { setenv(name, value, 1) } else { unsetenv(name) } }
        }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 100)
        let model = SettingsModel(bar: BarController(engine: engine))
        for language in ["De", "En"] {
            engine.command(["cmd": "set", "settings": ["language_chosen": true, "language": language, "mascot": true]])
            model.reload()
            XCTAssertEqual(model.german, language == "De")
            model.showsAntics = true
            for to in News.targets {
                let view = SettingsView(model: model, selected: to.part)
                guard let part = view.parts.first(where: { $0.id == to.part }) else {
                    XCTFail("Teil \(to.part) fehlt")
                    continue
                }
                guard let row = to.row else { continue }
                let title = model.t(row.de, row.en)
                XCTAssertTrue(part.cards().flatMap(\.rows).contains { $0.id == title }, "\(language): \(to.part) hat keine Zeile „\(title)“")
            }
        }
    }
}
