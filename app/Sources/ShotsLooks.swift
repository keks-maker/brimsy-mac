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

    /// Die geschlossene Notch mit Song und Helfern und die Musikseite mit zwei
    /// Playern, dunkel und hell.
    static func songAndPlayers(_ home: URL, _ dir: URL) {
        setenv("BRIMSY_HOME", home.path, 1)
        for style in ["Classic", "Light"] {
            let engine = engine(now: 30000)
            engine.setScreen(1512, 900, 2)
            engine.setMaxWidth(380)
            engine.command(["cmd": "appearance", "dark": style == "Classic"])
            engine.command(["cmd": "set", "settings": ["style": style, "agents": ["show": "Always"], "pages": ["music": true, "water": false]]])
            var t = 30000.0
            let song: [String: Any] = ["app_id": "com.apple.Music", "app_name": "Music", "title": "Paper Lanterns", "artist": "Northbound",
                                       "duration": 200, "position": 42, "playing": true]
            engine.command(["cmd": "media", "session": song])
            for (i, helper) in ["claude", "codex"].enumerated() {
                let session = ["webshop", "shop-api"][i]
                engine.command(["cmd": "hook", "helper": helper,
                                "json": #"{"session_id":"\#(session)","cwd":"/w/\#(session)","hook_event_name":"PreToolUse","tool_name":"Edit"}"#])
                write(scene(engine, advance(engine, &t, 3)), dir, "song-helfer-\(i + 1)-\(style)")
            }
            let other: [String: Any] = ["app_id": "com.apple.Safari", "app_name": "Safari", "title": "A video", "artist": "",
                                        "duration": 300, "position": 10, "playing": true]
            engine.command(["cmd": "players", "elected": 1, "players": [["pid": 1, "new_art": false, "session": song],
                                                                         ["pid": 2, "new_art": false, "session": other]]])
            for (key, app) in [("com.apple.Safari", "com.apple.Safari"), ("com.apple.Music", "com.apple.Music")] {
                var box = CGRect(x: 0, y: 0, width: 256, height: 256)
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app),
                   let icon = NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &box, context: nil, hints: nil),
                   let pixels = Images.pixels(icon, maxSide: 256) {
                    // Die Musikseite zeichnet es in 18 × 2 Pixeln.
                    for px in [32, 36, 40] { engine.putImage("app_icon@\(px)", "shell:AppsFolder\\" + key, pixels.w, pixels.h, pixels.data) }
                }
            }
            engine.command(["cmd": "open", "on": true])
            engine.command(["cmd": "page", "page": "music"])
            write(scene(engine, advance(engine, &t, 2)), dir, "musik-zwei-player-\(style)")
        }
    }
}
