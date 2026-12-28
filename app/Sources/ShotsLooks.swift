import AppKit

/// Bilder der Looks je Stil an der Notch und der Meldung über einen Download.
extension Shots {
    static func looks(_ home: URL, _ dir: URL) {
        setenv("BRIMSY_HOME", home.path, 1)
        let downloads = home.appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let engine = engine(now: 20000)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        engine.command(["cmd": "appearance", "dark": true])
        var t = 20000.0
        for style in ["Classic", "Smoke", "Light", "Frost", "Liquid"] {
            engine.command(["cmd": "set", "settings": ["style": style]])
            let presets = (engine.state()["looks"] as? [String: Any])?["presets"] as? Int ?? 0
            for i in 0..<presets {
                engine.command(["cmd": "style_look", "index": i])
                engine.command(["cmd": "open", "on": true])
                write(scene(engine, advance(engine, &t, 1.5)), dir, "look-\(style)-\(i)")
                engine.command(["cmd": "open"])
                _ = advance(engine, &t, 1)
            }
            engine.command(["cmd": "style_look", "index": 0])
        }
        engine.command(["cmd": "set", "settings": ["style": "Classic", "classic_look": ["opacity": 0.62]]])
        write(scene(engine, advance(engine, &t, 1)), dir, "look-Classic-eigen-zu")
        engine.command(["cmd": "set", "settings": ["classic_look": ["opacity": 1], "shelf_downloads": true,
                                                   "pages": ["shelf": true]]])
        engine.command(["cmd": "downloads_watch", "dir": downloads.path])
        let part = downloads.appendingPathComponent("a.part")
        try? Data("x".utf8).write(to: part)
        engine.command(["cmd": "downloads_changed"])
        try? FileManager.default.moveItem(at: part, to: downloads.appendingPathComponent(s("Rechnung.pdf", "Invoice.pdf")))
        engine.command(["cmd": "downloads_changed"])
        write(scene(engine, advance(engine, &t, 2)), dir, "meldung-download")
    }
}
