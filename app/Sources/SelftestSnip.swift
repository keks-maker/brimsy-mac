import AppKit

/// Das Foto beim Bildschirmausschnitt, vom gemeldeten Bild bis zum Text.
extension Selftest {
    static func snipPhoto() {
        // Ohne „Kopien mitlesen“: das Foto braucht es nicht.
        let s = Stage()
        s.settle()
        let file = s.home.appendingPathComponent("Bildschirmfoto Test.png")
        written("Testbild", (try? testShot().write(to: file)) != nil)
        // Vision lädt beim ersten Mal sein Modell und liest unter Last auch
        // einmal gar nichts: vor der Meldung
        // warten, bis es dieses Bild lesen kann.
        let started = Date()
        var warm: [String]?
        while warm?.joined().contains("Brimsy") != true, Date().timeIntervalSince(started) < 300 {
            var answered = false
            TextReader.lines(file.path) { warm = $0; answered = true }
            spin(for: 300) { answered }
        }
        let loaded = String(format: "Vision nach %.0f s: %@", Date().timeIntervalSince(started), warm?.joined(separator: " ") ?? "nichts")
        var done = false
        s.bar.services.photograph(file) { done = true }
        spin { done }
        s.run(0.5)
        check("neues Bildschirmfoto", "Meldung mit der Figur und Kamera", s.now("peek"), s.now("peek").contains("Snip"))
        s.still { s.snap("Figur zielt") }
        // Das Vorschaubild kommt von einem eigenen Faden.
        s.still { spin(for: 1) { false } }
        s.run(1.6)
        s.still { s.snap("Blitz und Foto") }
        s.run(2)
        s.still { s.snap("Foto und Knöpfe") }
        // Die Knöpfe von rechts: Ablage, Sichern, Bearbeiten, Text kopieren.
        let button = { (i: Int) in 
            s.click(CGFloat(s.frame.w) / 2 + CGFloat(342 / 2 - 12 - 15 - 32 * i), 30)
            // Der Klick wirkt mit dem nächsten Bild.
            s.run(0.1)
        }
        // Zuerst die Ablage: das Lesen dauert, und so lange bleibt die Meldung nicht.
        button(0)
        s.run(0.5)
        s.still { s.snap("auf der Ablage") }
        let stored = (try? String(contentsOf: s.home.appendingPathComponent("data.json"), encoding: .utf8)) ?? ""
        check("Auf die Ablage", "die Datei selbst liegt dort", stored.contains("Bildschirmfoto Test.png") ? "ja" : "nein",
              stored.contains("Bildschirmfoto Test.png"))
        let pasteboard = ClipboardService.configured
        pasteboard.clearContents()
        // Die Meldung steht nur Sekunden, und vor einem Klick holt die Brücke
        // die echte Zeit nach: hier darf nichts warten. Die Pause ist so lang,
        // wie ein ausgelasteter Mac sie machen kann, und darf nichts ändern.
        s.still { Thread.sleep(forTimeInterval: 3) }
        button(3)
        let held = s.now("peek")
        // Der Auftrag, die Zwischenablage zu füllen, geht mit dem nächsten Bild hinaus.
        spin(for: 30) {
            s.run(0.05)
            return pasteboard.string(forType: .string) != nil
        }
        let text = pasteboard.string(forType: .string) ?? ""
        check("Text kopieren", "der Text des Bildes auf der Zwischenablage", text.isEmpty ? "leer (Meldung nach dem Klick: \(held.isEmpty ? "weg" : held), \(loaded))" : text,
              text.contains("Brimsy"))
        s.run(20)
        check("danach", "Meldung wieder weg, Datei unverändert da", s.now("peek").isEmpty ? "weg" : s.now("peek"),
              s.now("peek").isEmpty && FileManager.default.fileExists(atPath: file.path))
    }

    /// Ohne die Seite Zwischenablage: Meldung und Knöpfe wie sonst.
    static func snipWithoutClipboard() {
        let s = Stage()
        s.settle()
        s.engine.command(["cmd": "set", "settings": ["pages": ["clipboard": false, "shelf": false], "clip_images": false]])
        s.run(0.5)
        // Der echte Weg: die Dateiereignisse eines eigenen Ordners, gesichert
        // wie von macOS (versteckt, gekennzeichnet, umbenannt), in der Größe
        // eines Retina-Bildschirms.
        let folder = s.home.appendingPathComponent("Fotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let watch = ScreenshotWatch(folder: { folder })
        watch.onShot = { s.bar.services.photograph($0) }
        defer { watch.stop() }
        watch.start()
        spin { watch.running }
        let file = folder.appendingPathComponent("Bildschirmfoto ohne Seite.png")
        let hidden = folder.appendingPathComponent(".Bildschirmfoto ohne Seite.png")
        written("Testbild", (try? testShot(width: 3456, height: 2234).write(to: hidden)) != nil)
        _ = setxattr(hidden.path, "com.apple.metadata:kMDItemIsScreenCapture", "true", 4, 0, 0)
        let saved = Date()
        try? FileManager.default.moveItem(at: hidden, to: file)
        spin { s.now("peek").contains("Snip") }
        let took = Date().timeIntervalSince(saved)
        check("vom Sichern bis zur Meldung", "unter 0,5 s", String(format: "%.2f s", took), took < 0.5)
        s.run(0.3)
        check("ohne Seite Zwischenablage", "die Meldung kommt trotzdem", s.now("peek").isEmpty ? "keine" : s.now("peek"),
              s.now("peek").contains("Snip"))
        s.still { spin(for: 1) { false } }
        s.run(3.5)
        s.still { s.snap("ohne Seite und Ablage") }
        let dir = URL(fileURLWithPath: s.engine.state()["clips_dir"] as? String ?? "/")
        let copies = { (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.count ?? 0 }
        let while_ = copies()
        s.run(25)
        check("danach", "keine Kopie und kein Verlauf, Datei da", "\(while_) → \(copies()) Kopien",
              while_ == 1 && copies() == 0 && FileManager.default.fileExists(atPath: file.path))
    }

    /// Ein Bild mit Schrift, damit es etwas zu lesen gibt.
    private static func testShot(width: Int = 640, height: Int = 400) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor.white.setFill()
        NSRect(x: 40, y: 120, width: 560, height: 160).fill()
        ("Hallo Brimsy" as NSString).draw(at: NSPoint(x: 90, y: 170), withAttributes: [
            .font: NSFont.systemFont(ofSize: 64, weight: .semibold), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    /// Den Hauptfaden laufen lassen, bis eine Antwort da ist.
    private static func spin(for seconds: Double = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !until(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }
}
