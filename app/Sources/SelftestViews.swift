import AppKit
import SwiftTerm
import SwiftUI

/// Einstellungen und Rex-Terminal, in Fenstern, die nie gezeigt werden.
extension Selftest {
    private static func spin(_ secs: Double) {
        let end = Date().addingTimeInterval(secs)
        while Date() < end { RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.05))) }
    }

    private static func host(_ view: some View, _ appearance: NSAppearance.Name) -> (NSWindow, NSView) {
        let hosted = NSHostingView(rootView: view)
        hosted.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosted.fittingSize), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = hosted.appearance
        window.contentView = hosted
        hosted.layoutSubtreeIfNeeded()
        return (window, hosted)
    }

    private static func render(_ view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    /// Wie viele Pixel rechts der Seitenleiste verschieden sind; `nil`, wenn
    /// sich die Bilder nicht vergleichen lassen.
    private static func changed(_ a: CGImage, _ b: CGImage) -> Int? {
        let x = Stage.bytes(a), y = Stage.bytes(b)
        guard a.width == b.width, a.height == b.height, x.count == y.count else { return nil }
        let from = 212 * a.width / 780, step = a.bitsPerPixel / 8, row = a.bytesPerRow
        var n = 0
        x.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            y.withUnsafeBytes { (q: UnsafeRawBufferPointer) in
                for line in 0..<a.height {
                    for column in from..<a.width {
                        let i = line * row + column * step
                        if abs(Int(p[i]) - Int(q[i])) + abs(Int(p[i + 1]) - Int(q[i + 1])) + abs(Int(p[i + 2]) - Int(q[i + 2])) > 6 { n += 1 }
                    }
                }
            }
        }
        return n
    }

    /// Schalter und Knöpfe, die über den Rand ragen oder schmaler sind als ihr
    /// Inhalt. Texte zeichnet SwiftUI selbst, die lassen sich so nicht messen.
    private static func cut(_ root: NSView, _ measured: inout Int) -> [String] {
        var found: [String] = []
        func walk(_ view: NSView) {
            if view is NSControl, !view.isHiddenOrHasHiddenAncestor, view.frame.width > 0 {
                measured += 1
                let at = view.convert(view.bounds, to: root), wants = view.intrinsicContentSize.width
                if at.minX < -0.5 || at.maxX > root.bounds.width + 0.5 || (wants > 0 && view.frame.width < wants - 1) {
                    found.append("\(type(of: view)) \(Int(at.minX))–\(Int(at.maxX)), \(Int(view.frame.width)) von \(Int(wants))")
                }
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return found
    }

    static func settings() {
        let s = Stage()
        let model = SettingsModel(bar: s.bar)
        // Die gewählte Sprache und eine zweite, damit auch der Wechsel geprüft ist.
        for (first, language) in [Shots.code, Shots.code == "De" ? "En" : "De"].enumerated().map({ ($0.offset == 0, $0.element) }) {
            s.engine.command(["cmd": "set", "settings": ["language_chosen": true, "language": language]])
            model.reload()
            for (appearance, look) in [(NSAppearance.Name.aqua, "hell"), (.darkAqua, "dunkel")] {
                autoreleasepool {
                    jumps(model, appearance, "\(language.lowercased()) \(look)", picture: (first && look == "dunkel") || (!first && look == "hell"))
                }
                autoreleasepool { pages(model, appearance, "\(language.lowercased()) \(look)") }
            }
        }
    }

    /// Jedes Sprungziel im Fenster in seiner festen Größe (es lässt sich nicht
    /// verkleinern), mit Rollbalken wie in der App.
    private static func jumps(_ model: SettingsModel, _ appearance: NSAppearance.Name, _ name: String, picture shows: Bool) {
        model.showsAntics = false
        var targets: [News.Target] = []
        for to in News.targets where !targets.contains(where: { $0.part == to.part && $0.row?.en == to.row?.en }) {
            targets.append(to)
        }
        var marked: [CGImage?] = [], slowest = 0.0, last = Date()
        let shown = targets.map { to in
            var view = SettingsView(model: model, selected: "news")
            view.jump = to
            last = Date()
            let hosted = host(view, appearance)
            spin(0.1)
            marked.append(render(hosted.1))
            slowest = max(slowest, -last.timeIntervalSinceNow)
            return (to, hosted)
        }
        // Bis auch beim letzten die 2,5 s um sind und die Markierung verblasst ist.
        spin(max(0.1, 3.2 + last.timeIntervalSinceNow))
        var missing: [String] = [], stays: [String] = []
        for (i, (to, (window, view))) in shown.enumerated() {
            defer { window.close() }
            let part = SettingsView(model: model, selected: to.part).parts.first { $0.id == to.part }
            let title = to.row.map { model.t($0.de, $0.en) }
            guard let part, title == nil || part.cards().flatMap(\.rows).contains(where: { $0.id == title }) else {
                missing.append("\(to.part)/\(title ?? "-") fehlt")
                continue
            }
            guard let first = marked[i], let second = render(view) else {
                missing.append("\(to.part)/\(title ?? "-") nicht gezeichnet")
                continue
            }
            if let title {
                // Die Markierung ist im sichtbaren Ausschnitt und geht wieder.
                if let n = changed(first, second) {
                    if n < 1000 { missing.append("\(to.part)/\(title) nicht sichtbar markiert") }
                } else {
                    missing.append("\(to.part)/\(title): Bildgröße ungleich")
                }
                spin(0.02)
                if let third = render(view), let n = changed(second, third) {
                    if n != 0 { stays.append("\(to.part)/\(title)") }
                } else {
                    missing.append("\(to.part)/\(title): nicht vergleichbar")
                }
            } else {
                // Ohne Zeile: der Teil selbst, wie beim Öffnen.
                let (w, direct) = host(SettingsView(model: model, selected: to.part), appearance)
                spin(0.05)
                if let reference = render(direct), let n = changed(second, reference) {
                    if n > 500 { missing.append("\(to.part): anderer Teil") }
                } else {
                    missing.append("\(to.part): nicht vergleichbar")
                }
                w.close()
            }
            if shows, i % 5 == 1 { picture("\(name) \(to.part)", small(first)) }
        }
        check("Sprungziele \(name)", "\(targets.count) gefunden und im Fenster markiert",
              missing.isEmpty ? "alle" : missing.joined(separator: "; "), missing.isEmpty && slowest < 2.5 && !targets.isEmpty)
        check("Markierung \(name)", "nach 2,5 s weg und bleibt weg", stays.isEmpty ? "weg" : "noch: " + stays.joined(separator: "; "), stays.isEmpty)
    }

    private static func pages(_ model: SettingsModel, _ appearance: NSAppearance.Name, _ name: String) {
        model.showsAntics = true
        var cuts: [String] = [], measured = 0
        let all = SettingsView(model: model, selected: "behaviour")
        for id in all.parts.map(\.id) {
            let (window, view) = host(SettingsView(model: model, selected: id, flat: true), appearance)
            cuts += cut(view, &measured).map { "\(id): \($0)" }
            if view.fittingSize.width > 780.5 { cuts.append("\(id): \(Int(view.fittingSize.width)) breit") }
            window.close()
        }
        let (window, side) = host(all.sidebar.frame(width: 210), appearance)
        let height = side.fittingSize.height
        window.close()
        if height > 620 { cuts.append("Seitenleiste \(Int(height)) hoch") }
        check("Fenster 780 × 620 \(name)", "nichts abgeschnitten (Schalter, Knöpfe, Seitenleiste)",
              cuts.isEmpty ? "\(all.parts.count) Seiten, \(measured) Schalter und Knöpfe, Leiste \(Int(height)) hoch" : cuts.prefix(5).joined(separator: "; "),
              cuts.isEmpty && measured > 0)
    }

    private static func small(_ image: CGImage) -> CGImage? {
        let w = 390, h = image.height * w / image.width
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Die Meldung `theme` im Datenstrom von Rex, ohne Rex: Begrüßung, dann die
    /// Meldung, gelesen wie in `RexLink`, gesetzt wie im `TerminalController`.
    static func rex() {
        var stream = RexWire.Stream()
        let nonce: UInt64 = 123_456_789
        var greeting = Data([0x81] + [UInt8](repeating: 0, count: 23))
        withUnsafeBytes(of: nonce.littleEndian) { greeting.append(contentsOf: $0) }
        _ = stream.feed(greeting)
        let theme = { (json: String) -> RexTheme? in
            for case .control(let c) in stream.feed(Data("\u{1b}_rex1;\(nonce);{\"type\":\"theme\",\(json)}\u{1b}\\".utf8))
            where c["type"] as? String == "theme" {
                return RexTheme(message: c)
            }
            return nil
        }
        let pane = TerminalPane()
        var switched: [Bool] = []
        pane.appearance = NSAppearance(named: .darkAqua)
        pane.appearanceSwitched = { switched.append($0) }
        pane.fit(cols: 48, rows: 8)
        pane.seat(NSRect(x: TerminalPane.edge, y: 0, width: 420, height: 160))
        let window = NSWindow(contentRect: pane.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = pane
        defer { window.close() }
        pane.show(Data((1...40).map { Shots.s("Zeile \($0) im Verlauf", "line \($0) of the history") }.joined(separator: "\r\n").utf8))
        pane.term.scroll(toPosition: 0)
        pane.term.selectAll()
        let selection = pane.term.getSelection() ?? ""
        // Der Grund liegt im Layer, der Text im Abzug.
        let shot = { () -> CGImage? in
            pane.layout()
            pane.term.display()
            guard let text = render(pane),
                  let ctx = CGContext(data: nil, width: text.width, height: text.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let all = CGRect(x: 0, y: 0, width: text.width, height: text.height)
            ctx.setFillColor(pane.layer!.backgroundColor!)
            ctx.fill(all)
            ctx.draw(text, in: all)
            return ctx.makeImage()
        }
        var images: [Data] = []
        // Grund und Schrift (ungewählter Text) je Thema.
        let looks: [(String, NSAppearance.Name, String, UInt32, UInt32)] = [
            ("dunkel", .darkAqua, ##""foreground":"#dddddd","background":"#1d1f21","scheme":"dark""##, 0x1D1F21, 0xDDDDDD),
            ("hell", .aqua, ##""foreground":"#4d3f33","background":"#fbf3dd","scheme":"light""##, 0xFBF3DD, 0x4D3F33),
            ("wieder dunkel", .darkAqua, ##""foreground":"#dddddd","background":"#1d1f21","scheme":"dark""##, 0x1D1F21, 0xDDDDDD),
        ]
        for (name, appearance, json, ground, ink) in looks {
            pane.appearance = NSAppearance(named: appearance)
            pane.theme = theme(json)
            let image = shot()
            picture(name, image.flatMap(small))
            images.append(image.map(Stage.bytes) ?? Data())
            let got = TerminalPane.rgb(NSColor(cgColor: pane.layer!.backgroundColor!)!)
            let kept = pane.term.getSelection() == selection && pane.term.scrollPosition == 0
            check("Thema \(name)", String(format: "Grund %06X, Auswahl und Scrollstand bleiben", ground),
                  String(format: "Grund %06X, Scrollstand %.2f, Auswahl %@", got, pane.term.scrollPosition,
                         pane.term.getSelection() == selection ? "gleich" : "anders"), got == ground && kept && !selection.isEmpty)
            // Die Schrift an nicht ausgewähltem Text: kurz abwählen.
            pane.term.selectNone()
            let plain = shot()
            let other: UInt32 = ink == 0x4D3F33 ? 0xDDDDDD : 0x4D3F33
            let own = plain.map { Stage.pixels($0, near: ink, within: 12) } ?? 0
            let foreign = plain.map { Stage.pixels($0, near: other, within: 12) } ?? 0
            check("Schrift \(name)", String(format: "Text in %06X, nicht in der Farbe des anderen Themas", ink),
                  "\(own) Pixel, fremde Farbe \(foreign)", own > 200 && foreign * 20 < own)
            pane.term.selectAll()
        }
        check("Bild des Terminals", "hell anders, wieder dunkel wie zuerst",
              "hell \(images[1] == images[0] ? "gleich" : "anders"), zurück \(images[2] == images[0] ? "gleich" : "anders")",
              images[1] != images[0] && images[2] == images[0])
        check("Wechsel des Macs", "an Rex gemeldet: hell, dunkel", switched.map { $0 ? "dunkel" : "hell" }.joined(separator: ", "),
              Array(switched.suffix(2)) == [false, true])
    }
}
