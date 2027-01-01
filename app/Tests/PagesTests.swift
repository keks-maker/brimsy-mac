import AppKit
import SwiftUI
import XCTest

/// Die Liste der Seiten und ihre Unterseiten: Weg hin und zurück, Suche,
/// Sprünge und getrenntes Zurücksetzen.
final class PagesTests: XCTestCase {
    private func model() -> SettingsModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-pages-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 1000)
        let model = SettingsModel(bar: BarController(engine: engine))
        model.send(["cmd": "set", "settings": ["language_chosen": true, "language": "De"]])
        return model
    }

    private func view(_ model: SettingsModel, _ part: String = "pages") -> SettingsView {
        SettingsView(model: model, selected: part)
    }

    private func rows(_ view: SettingsView, _ part: String) -> [Row] {
        view.parts.first { $0.id == part }?.cards().flatMap(\.rows) ?? []
    }

    func testEveryPageAndTheCalendarOpensItsSubpageAndLeadsBack() {
        let view = view(model())
        let under = view.parts.filter { $0.parent == "pages" }
        XCTAssertEqual(Set(rows(view, "pages").compactMap(\.opens)), Set(under.map(\.id)))
        XCTAssertEqual(under.count, SettingsView.pageKeys.count + 1)
        for sub in under {
            XCTAssertEqual(view.listed(sub.id), "pages", sub.id)
        }
        // Der Kalender steht als eigene Karte ohne Seitenschlüssel darunter.
        let last = view.parts.first { $0.id == "pages" }?.cards().last
        XCTAssertEqual(last?.title, "Ohne Seite")
        XCTAssertEqual(last?.rows.map(\.opens), ["calendar"])
        XCTAssertEqual(last?.rows.first?.hint, "Öffnet sich mit einem Klick auf Datum und Uhrzeit in der offenen Notch")
        for word in ["Termine", "Erinnerung"] {
            XCTAssertEqual(last?.rows.first?.matches(word), true, word)
        }
        XCTAssertNil(under.first { $0.id == "calendar" }?.page)
    }

    func testThePageSwitchesAreOnlyInTheList() {
        let view = view(model())
        for (part, title) in [("devices", "Seite „Geräte“ zeigen"), ("agent_page", "Seite anzeigen")] {
            XCTAssertFalse(rows(view, part).contains { $0.title == title }, part)
        }
        XCTAssertTrue(rows(view, "devices").contains { $0.title.hasPrefix("Mäuse, Tastaturen") })
    }

    func testTheSearchLeadsToTheSubpageAndKnowsTheOldNames() {
        let view = view(model())
        let hit = view.search("Tagesziel")
        XCTAssertEqual(hit.map { $0.0.id }, ["water"])
        XCTAssertEqual(hit.first?.1.first?.rows.first?.title, "Tagesziel")
        for (old, page) in [("Seite „Geräte“ zeigen", "Geräte"), ("Seite anzeigen", "Agenten")] {
            let found = view.search(old).first { $0.0.id == "pages" }
            XCTAssertEqual(found?.1.flatMap(\.rows).map(\.title), [page], old)
        }
        let all = view.search("Seiten ein- und ausschalten").first { $0.0.id == "pages" }
        XCTAssertEqual(all?.1.flatMap(\.rows).count, rows(view, "pages").count)
    }

    func testResetOfTheListAndOfASubpageStayApart() throws {
        let model = model()
        model.send(["cmd": "set", "settings": ["pages": ["water": false], "water": ["goal_ml": 3000]]])
        let view = view(model)
        let list = try XCTUnwrap(view.parts.first { $0.id == "pages" })
        let water = try XCTUnwrap(view.parts.first { $0.id == "water" })
        model.send(["cmd": "reset", "keys": list.keys])
        XCTAssertTrue(model.value("pages.water", false))
        XCTAssertEqual(model.value("water.goal_ml", 0), 3000)
        model.send(["cmd": "set", "settings": ["pages": ["water": false]]])
        model.send(["cmd": "reset", "keys": water.keys])
        XCTAssertFalse(model.value("pages.water", true))
        XCTAssertEqual(model.value("water.goal_ml", 0), 1500)
    }

    /// Ein Sprung im Fenster in seiner Grundgröße: die Unterseite erscheint wie
    /// direkt geöffnet, mit markiertem Eintrag „Seiten“.
    func testAJumpShowsTheSubpage() {
        let model = model()
        func picture(_ view: SettingsView) -> Data? {
            let hosted = NSHostingView(rootView: view)
            hosted.sizingOptions = []
            let size = NSSize(width: SettingsView.width, height: SettingsView.height)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosted
            defer { window.close() }
            let end = Date().addingTimeInterval(0.4)
            while Date() < end {
                hosted.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            guard let rep = hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds) else { return nil }
            hosted.cacheDisplay(in: hosted.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])
        }
        var jumping = view(model, "general")
        jumping.jump = News.Target("water")
        let jumped = picture(jumping)
        XCTAssertNotNil(jumped)
        XCTAssertEqual(jumped, picture(view(model, "water")))
        XCTAssertNotEqual(jumped, picture(view(model, "pages")))
    }
}
