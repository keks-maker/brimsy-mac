import AppKit
import XCTest

/// Zähler, abhängige Schalter, „Rückgängig“, Vorhören, Hinweise und Anrede des Einstellungsfensters.
final class SettingsFixTests: XCTestCase {
    private static func isMasculine(_ text: String) -> Bool {
        [#"\b(den|dem|des|im|am|vom|zum|beim|ins|ans|ein|einen|einem|kein|keinen)( \p{Ll}+(e|en|em))? Notch\b"#,
         #"\b([Gg]eschlossene[rm]|[Zz]ugeklappte[rm]|[Oo]ffene[rm]) Notch\b"#,
         #"(^|[.:;!?] |\bund |\bdass |\bsich |\bist |\bdann meldet |\bdann )[Dd]er( \p{Ll}+e)? Notch\b"#]
            .contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private func settings() -> (SettingsView, SettingsModel) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-fix-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 1000)
        let model = SettingsModel(bar: BarController(engine: engine))
        model.send(["cmd": "set", "settings": ["language_chosen": true, "language": "De"]])
        return (SettingsView(model: model, selected: "general"), model)
    }

    private func rows(_ view: SettingsView, _ part: String) -> [Row] {
        view.parts.first { $0.id == part }?.cards().flatMap(\.rows) ?? []
    }

    func testCountersGoToTheNextMultipleOfTheirStep() {
        XCTAssertEqual(SettingsView.stepped(1, up: true, 1...120, 5), 5)
        XCTAssertEqual(SettingsView.stepped(5, up: true, 1...120, 5), 10)
        XCTAssertEqual(SettingsView.stepped(1, up: true, 1...60, 5), 5)
        XCTAssertEqual(SettingsView.stepped(23, up: false, 1...120, 5), 20)
        XCTAssertEqual(SettingsView.stepped(5, up: false, 1...120, 5), 1)
        XCTAssertEqual(SettingsView.stepped(120, up: true, 1...120, 5), 120)
        XCTAssertEqual(SettingsView.stepped(1, up: false, 1...60, 5), 1)
    }

    func testSwitchesThatNeedTheDevicesPageAreGreyWithoutIt() {
        let (view, model) = settings()
        for on in [false, true] {
            model.send(["cmd": "set", "settings": ["pages": ["devices": on]]])
            for title in ["Akkus oben in der Notch zeigen", "Bei schwachem Akku warnen", "Warnen bei",
                          "Anzeigen, ob Logitech-Geräte laden"] {
                XCTAssertEqual(rows(view, "devices").first { $0.id == title }?.off, !on, title)
            }
        }
    }

    func testAChangeAfterResetDropsTheUndo() {
        var state = ResetState()
        state.keep("water", ["a": 1], "primary")
        guard case .undo = state.button("water", changed: false) else { return XCTFail("Rückgängig fehlt") }
        state.changes("water", true)
        guard case .reset = state.button("water", changed: true) else { return XCTFail("Zurücksetzen fehlt") }
        // Auch wieder auf Werk gestellt bleibt das alte Rückgängig weg.
        state.changes("water", false)
        guard case .none = state.button("water", changed: false) else { return XCTFail("Rückgängig kam wieder") }
    }

    func testANewPreviewStopsTheOneStillPlaying() {
        final class Fake: Playable {
            var sounding = false
            func play() -> Bool { sounding = true; return true }
            func stop() -> Bool { sounding = false; return true }
        }
        let a = Fake(), b = Fake()
        Sounds.start(a)
        Sounds.start(b)
        XCTAssertFalse(a.sounding)
        XCTAssertTrue(b.sounding)
    }

    func testShortcutsSayWhenTheirPageIsOff() {
        let (view, model) = settings()
        model.send(["cmd": "set", "settings": ["pages": ["todo": false, "pomodoro": false, "water": false]]])
        for title in ["Kalender", "Timer", "Trinken eintragen", "Neue Aufgabe"] {
            XCTAssertEqual(rows(view, "shortcuts").first { $0.id == title }?.hint, "Die Seite ist ausgeschaltet", title)
        }
        XCTAssertNotNil(rows(view, "opening").first { $0.id == "Immer ausweichen: Tastenkürzel" })
    }

    func testHelpersThatMustBeApprovedSaySo() {
        let (view, _) = settings()
        XCTAssertTrue(view.approveHint("codex", linked: true)?.contains("/hooks") == true)
        XCTAssertNotNil(view.approveHint("hermes", linked: true))
        XCTAssertNil(view.approveHint("codex", linked: false))
        XCTAssertNil(view.approveHint("claude", linked: true))
    }

    /// „Sie“, und die Notch ist weiblich: nie „der Notch“ als Subjekt, „den“, „dem“ oder „im Notch“.
    func testGermanSaysSieAndTheNotchIsFeminine() throws {
        for wrong in ["Der Notch ist auf", "Ein Hinweis im Notch", "Ein Punkt am Notch", "im geschlossenen Notch",
                      "Größe des Notch", "Dann ist der Notch da", "Der geschlossene Notch kann weg", "beim Notch",
                      "Geschlossener Notch"] {
            XCTAssertTrue(Self.isMasculine(wrong), wrong)
        }
        for right in ["Die Notch folgt der Maus", "Mit der Maus zur Notch", "Größe der Notch", "Breite der offenen Notch",
                      "In der geschlossenen Notch", "the notch"] {
            XCTAssertFalse(Self.isMasculine(right), right)
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = [root.appendingPathComponent("project.yml"),
                     root.appendingPathComponent("Resources/Localization/de.lproj/InfoPlist.strings")]
        for dir in [root.appendingPathComponent("Sources"), root.appendingPathComponent("../bridge/src")] {
            let found = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            files += found.filter { ["swift", "rs"].contains($0.pathExtension) && !$0.lastPathComponent.hasPrefix("L10nTable") }
        }
        let du = try NSRegularExpression(pattern: #"\b([Dd]u|[Dd]ir|[Dd]ich|[Dd]ein(e|em|en|er|es)?|Beende|zieh)\b"#)
        // Nur Texte: Zeichenketten mit mehr als einem Wort.
        let literal = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        for file in files {
            for (n, line) in try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
                let all = String(line)
                for match in literal.matches(in: all, range: NSRange(all.startIndex..., in: all)) {
                    let text = String(all[Range(match.range(at: 1), in: all)!])
                    guard text.contains(" ") else { continue }
                    if du.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil || Self.isMasculine(text) {
                        XCTFail("\(file.lastPathComponent):\(n + 1): \(text.prefix(120))")
                    }
                }
            }
        }
    }
}
