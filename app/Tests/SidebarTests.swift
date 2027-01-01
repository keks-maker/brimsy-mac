import AppKit
import SwiftUI
import XCTest

/// Die Seitenleiste der Einstellungen: jede Seite steht immer darin, und die
/// gewählte ist zu sehen, auch in einem niedrigen Fenster.
final class SidebarTests: XCTestCase {
    private func model() -> SettingsModel {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-side-\(getpid())")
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

    /// Das Fenster in seiner kleinsten Höhe, nie gezeigt.
    private func host(_ view: SettingsView) -> (NSWindow, NSView) {
        let hosted = NSHostingView(rootView: view)
        hosted.sizingOptions = []
        let size = NSSize(width: SettingsView.width, height: SettingsView.minHeight)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        let end = Date().addingTimeInterval(0.15)
        while Date() < end {
            hosted.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return (window, hosted)
    }

    private func sidebar(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.frame.width <= 211 { return scroll }
        return view.subviews.lazy.compactMap { self.sidebar($0) }.first
    }

    /// Die Akzentfarbe so, wie SwiftUI sie hier wirklich malt: ab macOS 27 ist
    /// `Color.accentColor` nicht mehr dieselbe wie `controlAccentColor`.
    private func painted() -> NSColor? {
        let view = NSHostingView(rootView: Color.accentColor.frame(width: 8, height: 8))
        view.frame = NSRect(x: 0, y: 0, width: 8, height: 8)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
    }

    /// Die oberste und unterste Zeile der Markierung in der Leiste, in Punkten von oben.
    private func marked(_ view: NSView) -> ClosedRange<Int>? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds), let a = painted(),
              // Auf dem hellen Grund der Leiste muss die Farbe zu unterscheiden sein.
              a.saturationComponent > 0.3 else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = rep.pixelsWide / Int(view.bounds.width)
        // Links neben dem Symbol hat nur die Markierung Farbe; rechts liegt je nach
        // Systemeinstellung der Rollbalken darüber.
        let rows = (0..<Int(view.bounds.height)).filter { y in
            guard let c = rep.colorAt(x: 14 * scale, y: y * scale)?.usingColorSpace(.sRGB) else { return false }
            return abs(c.redComponent - a.redComponent) + abs(c.greenComponent - a.greenComponent)
                + abs(c.blueComponent - a.blueComponent) < 0.1
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first...last
    }

    func testEveryPageIsAlwaysListedAndTheChosenOneIsSeen() throws {
        let model = model()
        let parts = SettingsView(model: model, selected: "general").parts
        let ids = parts.map(\.id)
        let listed = parts.filter { $0.parent == nil }.map(\.id)
        let full = SettingsView(model: model, selected: "general").sidebarHeight
        // Die elf Einträge passen auch in das niedrigste Fenster.
        XCTAssertLessThanOrEqual(full, SettingsView.minHeight)
        var heights = Set<Int>()
        for id in ids {
            let (window, view) = host(SettingsView(model: model, selected: id))
            defer { window.close() }
            let scroll = try XCTUnwrap(sidebar(view), id)
            heights.insert(Int(scroll.documentView?.frame.height ?? 0))
            let mark = try XCTUnwrap(marked(view), "\(id): Markierung nicht zu sehen")
            XCTAssertGreaterThanOrEqual(mark.count, 14, "\(id): nur halb zu sehen")
        }
        XCTAssertEqual(heights.count, 1, "die Leiste ändert sich mit der Seite: \(heights)")
        // Alle Zeilen: mehr als 20 Punkte je Eintrag; Unterseiten stehen nicht darin.
        XCTAssertGreaterThan(heights.first ?? 0, listed.count * 20)
        XCTAssertFalse(listed.contains("music"))
        XCTAssertTrue(listed.contains("pages"))
    }

    func testAJumpFromWhatIsNewScrollsTheSidebarToItsPage() throws {
        let model = model()
        let all = SettingsView(model: model, selected: "news")
        let order = all.parts.filter { $0.parent == nil }.map(\.id)
        let place = { (to: News.Target) in order.firstIndex(of: all.listed(to.part))! }
        let to = try XCTUnwrap(News.targets.max { place($0) < place($1) })
        var view = SettingsView(model: model, selected: "general")
        view.jump = to
        let (window, hosted) = host(view)
        defer { window.close() }
        XCTAssertNotNil(marked(hosted), to.part)
        let last = place(to)
        XCTAssertGreaterThan(sidebar(hosted)?.contentView.bounds.minY ?? 0, CGFloat(last * 20) - SettingsView.minHeight)
    }

    func testTheWindowOpensAsHighAsTheSidebarWithinTheScreen() {
        XCTAssertEqual(SettingsView.openHeight(sidebar: 800, room: 1000), 800)
        XCTAssertEqual(SettingsView.openHeight(sidebar: 800, room: 700), 700)
        XCTAssertEqual(SettingsView.openHeight(sidebar: 800, room: 300), SettingsView.minHeight)
        XCTAssertEqual(SettingsView.openHeight(sidebar: 400, room: 1000), SettingsView.height)
    }
}
