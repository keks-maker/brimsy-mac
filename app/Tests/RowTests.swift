import AppKit
import SwiftUI
import XCTest

/// Unveränderte Zeilen werden nicht neu aufgebaut (`Unchanged`); geänderte
/// Werte müssen trotzdem in den Bedienelementen ankommen.
final class RowTests: XCTestCase {
    private func pump(_ view: NSView) {
        let end = Date().addingTimeInterval(0.15)
        while Date() < end {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func model() -> SettingsModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-rows-\(getpid())")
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

    /// Die ganze Seite, hoch genug, dass jede Zeile aufgebaut ist; nie gezeigt.
    private func host(_ model: SettingsModel, _ page: String) -> (NSWindow, NSView) {
        let hosted = NSHostingView(rootView: SettingsView(model: model, selected: page, flat: true))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosted.fittingSize), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        pump(hosted)
        return (window, hosted)
    }

    private func picture(_ view: NSView) throws -> Data {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// Eine offene Seite sieht nach Änderungen aus wie eine frisch gebaute.
    func testRowsFollowTheSettings() throws {
        let model = model()
        let (window, open) = host(model, "opening")
        defer { window.close() }
        let before = try picture(open)

        let lift = model.value("lift_on_hover", true)
        model.send(["cmd": "set", "settings": ["lift_on_hover": !lift, "hover": "ClickOnly", "keep_place": "Long"]])
        model.send(["cmd": "set", "settings": ["aside": ["first": "Alt", "second": "Back"]]])
        // Die Schalter gleiten.
        for _ in 0..<5 { pump(open) }
        let (other, fresh) = host(model, "opening")
        defer { other.close() }
        for _ in 0..<5 { pump(fresh) }
        // Mit den Werten ändert sich die Höhe der Seite.
        window.setContentSize(other.contentLayoutRect.size)
        for _ in 0..<5 { pump(open) }

        let now = try picture(open)
        XCTAssertNotEqual(now, before)
        XCTAssertEqual(now, try picture(fresh))
    }

    /// Bei Hell/Dunkel zeichnet zuerst die Ansicht, die Brücke erfährt es erst
    /// danach: die Stilbilder müssen dann noch einmal nachkommen.
    func testStylePicturesFollowAnAppearanceGivenLate() throws {
        let app = NSApplication.shared
        let was = app.appearance
        defer { app.appearance = was }
        app.appearance = NSAppearance(named: .aqua)
        let model = model()
        model.send(["cmd": "set", "settings": ["style": "Liquid", "liquid_glass": ["mode": "Auto"]]])
        let (window, open) = host(model, "look")
        defer { window.close() }

        // Erst nur das Fenster: die Ansicht ist dunkel, die Brücke noch hell.
        window.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<5 { pump(open) }
        let early = try picture(open)

        // Jetzt die App: der Beobachter gibt es an die Brücke.
        app.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<5 { pump(open) }
        let now = try picture(open)
        XCTAssertNotEqual(now, early)
        let (other, fresh) = host(model, "look")
        defer { other.close() }
        for _ in 0..<5 { pump(fresh) }
        XCTAssertEqual(now, try picture(fresh))
    }

    /// Die Zeilen der KI-Helfer und die Stilbilder haben einen Stempel: was sie
    /// zeigen, muss trotzdem nachkommen.
    func testHelperRowsAndStylePicturesFollow() throws {
        let model = model()
        let claude = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]))
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let changes: [(String, [[String: Any]])] = [
            ("ai", [["cmd": "link", "helper": "claude", "on": true]]),
            ("ai", [["cmd": "set", "settings": ["mascot_kind": "Kero", "mascot_tint": "Pink",
                                                "agent_sessions": ["names": "Never", "figures": false]]]]),
            ("ai", [["cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi"]]),
            ("ai", [["cmd": "set", "settings": ["language": "En"]]]),
            ("look", [["cmd": "set", "settings": ["style": "Smoke"]]]),
            ("look", [["cmd": "style_look", "index": 1]]),
        ]
        for (page, commands) in changes {
            let (window, open) = host(model, page)
            defer { window.close() }
            let before = try picture(open)
            commands.forEach { model.send($0) }
            for _ in 0..<5 { pump(open) }
            let (other, fresh) = host(model, page)
            defer { other.close() }
            for _ in 0..<5 { pump(fresh) }
            window.setContentSize(other.contentLayoutRect.size)
            for _ in 0..<5 { pump(open) }
            let now = try picture(open)
            XCTAssertNotEqual(now, before, "\(page) \(commands)")
            XCTAssertEqual(now, try picture(fresh), "\(page) \(commands)")
        }
    }
}
