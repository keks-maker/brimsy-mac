import AppKit
import XCTest

/// „Spielt mit“, die einzelnen Animationen und der Sprung von einem Suchtreffer.
final class AnticsTests: XCTestCase {
    private func settings() -> (SettingsView, SettingsModel) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-antics-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 1000)
        let model = SettingsModel(bar: BarController(engine: engine))
        model.send(["cmd": "set", "settings": ["language_chosen": true, "language": "De", "mascot": true]])
        model.send(["cmd": "mood", "mood": "Playful"])
        return (SettingsView(model: model, selected: "general"), model)
    }

    private func rows(_ view: SettingsView, _ part: String) -> [Row] {
        view.parts.first { $0.id == part }?.cards().flatMap(\.rows) ?? []
    }

    func testThePlayingAlongCanStepAsideForMusic() throws {
        let (view, model) = settings()
        // Die Hooks landen im Testordner; ohne verbundenen Helfer gibt es die Zeile nicht.
        let claude = try XCTUnwrap(ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"])
        try FileManager.default.createDirectory(atPath: claude, withIntermediateDirectories: true)
        model.send(["cmd": "link", "helper": "claude", "on": true])
        model.send(["cmd": "set", "settings": ["agents": ["show": "AlwaysButMusic"]]])
        XCTAssertEqual(model.value("agents.show", ""), "AlwaysButMusic")
        let all = rows(view, "ai")
        let row = try XCTUnwrap(all.first { $0.id == "Maskottchen zeigt die Arbeit" })
        XCTAssertEqual(row.hint, "Läuft Musik, schaut es nur kurz vorbei")
        XCTAssertEqual(row.stamp?.contains("Die ganze Zeit, bei Musik weniger"), true)
        XCTAssertTrue(all.contains { $0.id == "Wenn mehrere Helfer arbeiten" }, "es bleibt stehen, wie bei „Die ganze Zeit“")
    }

    /// Alle 34 stehen in ihren Gruppen; eine geht einzeln aus.
    func testEveryAnimationHasItsSwitch() {
        let (view, model) = settings()
        model.showsAntics = true
        var bits: [String] = []
        for group in ["celebrates", "worries", "notices", "lingers", "petted", "music", "keys", "calls", "helpers"] {
            model.openDoes = group
            let all = rows(view, "mascot")
            XCTAssertEqual(Set(all.map(\.id)).count, all.count, group)
            bits += all.filter(\.indent).map(\.id)
        }
        XCTAssertEqual(bits.count, 32)
        XCTAssertEqual(Set(bits).count, 32)
        XCTAssertEqual(model.state["antics_count"] as? [Int], [34, 34])
        model.send(["cmd": "antic_bit", "key": "Loud", "on": false])
        XCTAssertEqual(model.state["antics_count"] as? [Int], [33, 34])
        XCTAssertTrue(rows(view, "mascot").contains { $0.hint == "33 von 34 Anlässen; zum Auswählen klicken" })
        // Ohne Gruppe keine Animationen darunter.
        model.send(["cmd": "antic", "key": "keys", "on": false])
        model.openDoes = "keys"
        XCTAssertEqual(rows(view, "mascot").filter(\.indent).count, 0)
    }

    /// Die Suche findet Zugeklapptes, und der Sprung klappt es auf.
    func testAHitOpensWhatHidesItsRow() throws {
        let (view, model) = settings()
        let hit = try XCTUnwrap(view.search("Sehr lauter Ton").first)
        XCTAssertEqual(hit.0.id, "mascot")
        let row = try XCTUnwrap(hit.1.flatMap(\.rows).first { $0.id == "Sehr lauter Ton" })
        XCTAssertFalse(rows(view, "mascot").contains { $0.id == row.id })
        row.reveal?()
        XCTAssertTrue(rows(view, "mascot").contains { $0.id == row.id })

        let knobs = model.looks["knobs"] as? [[String: Any]] ?? []
        let title = try XCTUnwrap(knobs.first?["title"] as? String)
        let knob = try XCTUnwrap(view.search(title).flatMap { p in p.1.flatMap(\.rows).map { (p.0, $0) } }.first { $0.1.id == title })
        XCTAssertFalse(rows(view, knob.0.id).contains { $0.id == title })
        knob.1.reveal?()
        XCTAssertTrue(rows(view, knob.0.id).contains { $0.id == title })
    }
}
