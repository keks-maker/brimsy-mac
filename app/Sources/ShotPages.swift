import AppKit

/// Bilder der Seiten, Meldungen und Anzeigen mit Beispieldaten.
extension Shots {
    static func pages(_ home: URL, _ dir: URL) {
        let fm = FileManager.default
        let files = home.appendingPathComponent(s("Beispiele", "Samples"))
        try? fm.createDirectory(at: files, withIntermediateDirectories: true)
        try? fm.createDirectory(at: home.appendingPathComponent("clips"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: home.appendingPathComponent("lyrics"), withIntermediateDirectories: true)
        setenv("BRIMSY_HOME", home.path, 1)
        let calendar = Calendar.current
        let day = { (offset: Int) in Agenda.day(calendar.date(byAdding: .day, value: offset, to: Date())!, calendar) }
        let task = { (id: Int, title: String, offset: Int, time: Int?, note: String) -> [String: Any] in
            var t: [String: Any] = ["id": id, "title": title, "date": day(offset), "list": 1, "note": note]
            t["time"] = time
            return t
        }
        json(["version": 3, "todo": ["tasks": [task(1, s("Rechnung bezahlen", "Pay the invoice"), 0, 1020, s("Bis Freitag", "By Friday")),
                                 task(2, s("Pflanzen gießen", "Water the plants"), 0, nil, ""),
                                 task(3, s("Zahnarzt anrufen", "Call the dentist"), 1, 540, ""),
                                 task(4, s("Paket abholen", "Pick up the parcel"), 2, nil, "")],
                       "next_id": 5]], home.appendingPathComponent("data.json"))
        // Songtext aus dem Zwischenspeicher, ohne Netz.
        let lines = (0..<12).map { i in String(format: "[00:%02d.00] %@", i * 5, (english
            ? ["Paper boats on the lake", "drifting into the night", "who knows where they go", "the wind has a plan"]
            : ["Papierboote auf dem See", "treiben leise in die Nacht", "keiner fragt wohin sie gehn", "und der Wind hat mitgedacht"])[i % 4]) }.joined(separator: "\n")
        let entry: [String: Any] = ["v": 1, "lookup": 9, "fetched_at": Int(Date().timeIntervalSince1970),
            "record": ["id": 1, "trackName": "Paper Boats", "artistName": "The Lanterns", "duration": 201, "syncedLyrics": lines]]
        json(entry, home.appendingPathComponent("lyrics/\(cacheKey("the lanterns", "paper boats", "201")).json"))

        let engine = engine(now: 5000)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        var t = 5000.0
        let run = { (secs: Double) -> BrimsyFrame in advance(engine, &t, secs) }
        let shot = { (name: String) in
            let f = run(1.2)
            write(scene(engine, f), dir, name)
        }
        engine.command(["cmd": "set", "settings": ["lyrics_online": false, "pages": ["devices": true], "todo": ["alerts": false]]])
        engine.command(["cmd": "volume", "level": 0.6, "muted": false])
        engine.command(["cmd": "media", "session": ["app_id": "com.apple.Music", "app_name": s("Musik", "Music"), "title": "Paper Boats",
                        "artist": "The Lanterns", "album": "Harbour", "duration": 201, "position": 22, "playing": true,
                        "can_prev": true, "can_next": true, "can_seek": true]])
        if let art = cover(256), let p = Images.pixels(art, maxSide: 256) {
            engine.putImage("art", "Paper Boats\u{1}The Lanterns", p.w, p.h, p.data)
        }
        write(scene(engine, run(1.2)), dir, "musik-leiste")
        styles(engine, dir, &t)
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "music"])
        shot("seite-musik")
        engine.command(["cmd": "set", "settings": ["lyrics_mode": true]])
        engine.command(["cmd": "page", "page": "music"])
        _ = run(0.5)
        Thread.sleep(forTimeInterval: 0.5)
        shot("seite-songtext")
        engine.command(["cmd": "set", "settings": ["lyrics_mode": false]])
        engine.command(["cmd": "media"])

        engine.command(["cmd": "page", "page": "pomodoro"])
        shot("seite-pomodoro")
        for _ in 0..<3 { engine.command(["cmd": "drink"]) }
        engine.command(["cmd": "page", "page": "water"])
        _ = run(2)
        shot("seite-wasser")

        let names = [s("Urlaubsplan.pdf", "Trip plan.pdf"), s("Foto.png", "Photo.png"), s("Notizen.txt", "Notes.txt")]
        let paths = names.map { files.appendingPathComponent($0).path }
        for p in paths { try? Data(count: 48_000).write(to: URL(fileURLWithPath: p)) }
        engine.command(["cmd": "page", "page": "shelf"])
        engine.command(["cmd": "drag_enter", "paths": paths])
        engine.command(["cmd": "drop", "paths": paths])
        engine.command(["cmd": "shelf_stat", "items": ShelfService.stat(paths)])
        engine.command(["cmd": "open", "on": true])
        _ = run(0.5)
        if let art = cover(128), let p = Images.pixels(art, maxSide: 128) {
            engine.putImage("thumb", paths[1], p.w, p.h, p.data)
        }
        shot("seite-ablage")

        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "todo"])
        shot("seite-aufgaben")
        engine.command(["cmd": "planner"])
        shot("seite-planer")
        engine.command(["cmd": "open", "on": false])
        _ = run(1.5)

        engine.command(["cmd": "clip_enabled", "on": true])
        engine.command(["cmd": "open", "on": true])
        for text in ["https://example.org/" + s("rezept", "recipe"), s("Bitte Milch und Brot mitbringen", "Please bring milk and bread"),
                     s("IBAN-Beispiel DE00 1234", "Sample IBAN DE00 1234")] {
            engine.command(["cmd": "clip_text", "text": text])
        }
        if let art = cover(200), let png = NSBitmapImageRep(cgImage: art).representation(using: .png, properties: [:]) {
            let file = home.appendingPathComponent("clips/00000000000000aa.png")
            try? png.write(to: file)
            engine.command(["cmd": "clip_image", "name": file.lastPathComponent, "w": 200, "h": 200, "hash": 170])
            engine.command(["cmd": "page", "page": "clipboard"])
            _ = run(0.5)
            if let p = Images.pixels(art, maxSide: 128) { engine.putImage("thumb", file.path, p.w, p.h, p.data) }
        }
        shot("seite-zwischenablage")

        engine.command(["cmd": "devices", "readings": [
            ["id": "1", "name": "Magic Mouse", "kind": "mouse", "percent": 76],
            ["id": "2", "name": "Magic Keyboard", "kind": "keyboard", "percent": 54],
            ["id": "3", "name": "AirPods Pro", "kind": "headset", "percent": 90, "parts": ["left": 90, "right": 100, "case": 7]]]])
        engine.command(["cmd": "dismiss"])
        engine.command(["cmd": "page", "page": "devices"])
        shot("seite-geraete")
        engine.command(["cmd": "devices", "readings": [
            ["id": "1", "name": "Magic Mouse", "kind": "mouse", "percent": 76, "charging": true],
            ["id": "2", "name": "Magic Keyboard", "kind": "keyboard", "percent": 54],
            ["id": "3", "name": "AirPods Pro", "kind": "headset", "percent": 90, "parts": ["left": 90, "right": 100, "case": 7]]]])
        shot("seite-laedt")
        // Ein Klick auf die dritte Kachel: die Teile der Ohrhörer.
        let width = CGFloat(run(0.1).w)
        let tile = CGPoint(x: 441 - (max(640, width + 40) - width) / 2, y: 78)
        engine.pointer(0, tile)
        engine.pointer(2, tile)
        engine.pointer(3, tile)
        shot("seite-geraete-teile")

        engine.command(["cmd": "calendar"])
        _ = run(1)
        engine.command(["cmd": "agenda", "events": [["day": day(0), "time": 600, "title": s("Zahnarzt", "Dentist"), "place": s("Praxis", "Clinic")],
                                                    ["day": day(0), "time": 1110, "title": s("Sport", "Gym"), "place": ""]]])
        shot("kalender")
        engine.command(["cmd": "calendar"])
        engine.command(["cmd": "open", "on": false])
        _ = run(1.5)

        let notice = { (name: String, command: [String: Any]) in
            engine.command(["cmd": "dismiss"])
            _ = run(1.5)
            engine.command(command)
            write(scene(engine, run(0.9)), dir, name)
        }
        engine.command(["cmd": "power", "percent": 64, "has_battery": true, "ac_online": false])
        notice("meldung-netzteil", ["cmd": "power", "percent": 64, "has_battery": true, "ac_online": true, "charging": true])
        notice("meldung-kopfhoerer", ["cmd": "headphones", "name": "AirPods Pro", "battery": 90])
        notice("meldung-geraet", ["cmd": "gear", "id": "4", "name": "MX Keys", "kind": "keyboard", "battery": 50, "connected": true])
        engine.command(["cmd": "network", "online": true])
        engine.command(["cmd": "network", "online": false])
        engine.command(["cmd": "dismiss"])
        write(scene(engine, run(4)), dir, "meldung-internet-weg")
        notice("anzeige-lautstaerke", ["cmd": "volume", "level": 0.8, "muted": false])
        engine.command(["cmd": "brightness", "level": 40])
        notice("anzeige-helligkeit", ["cmd": "brightness", "level": 70])
        engine.command(["cmd": "capslock", "on": false])
        notice("anzeige-feststelltaste", ["cmd": "capslock", "on": true])
    }

    private static func json(_ value: [String: Any], _ url: URL) {
        try? (try? JSONSerialization.data(withJSONObject: value))?.write(to: url)
    }

    /// Wie `lrclib::cache_key` (FNV-1a über die Felder).
    private static func cacheKey(_ parts: String...) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for part in parts {
            for b in Array(part.utf8) + [0] {
                h = (h ^ UInt64(b)) &* 0x100000001b3
            }
        }
        return String(format: "%016llx", h)
    }

    /// Ein gezeichnetes Beispielbild.
    private static func cover(_ side: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colors = [CGColor(srgbRed: 0.95, green: 0.55, blue: 0.35, alpha: 1), CGColor(srgbRed: 0.25, green: 0.2, blue: 0.55, alpha: 1)]
        let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: side / 3, y: side / 3, width: side / 3, height: side / 3))
        return ctx.makeImage()
    }

    /// Jeder Stil geöffnet, dazu die dünne Linie und die echte Notch.
    private static func styles(_ engine: Engine, _ dir: URL, _ t: inout Double) {
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "music"])
        for style in ["Classic", "Smoke", "Frost", "Liquid", "Light"] {
            engine.command(["cmd": "set", "settings": ["style": style]])
            write(scene(engine, advance(engine, &t, 1.2)), dir, "stil-" + style.lowercased())
        }
        engine.command(["cmd": "set", "settings": ["style": "Classic", "follow_rusty_alone": true]])
        engine.command(["cmd": "rusty", "dark": true, "material": "glass", "surface": 60, "accent": "#FF8800"])
        write(scene(engine, advance(engine, &t, 1.2)), dir, "stil-rusty-files")
        engine.command(["cmd": "rusty", "off": true])
        engine.command(["cmd": "set", "settings": ["follow_rusty_alone": false, "scale": 1.0]])
        engine.command(["cmd": "open"])
        engine.command(["cmd": "set", "settings": ["minimal": true]])
        write(scene(engine, advance(engine, &t, 1.5)), dir, "duenne-linie")
        engine.command(["cmd": "set", "settings": ["minimal": false]])
        engine.command(["cmd": "cutout", "w": 180, "h": 30])
        write(scene(engine, advance(engine, &t, 1.5)), dir, "echte-notch-zu")
        engine.command(["cmd": "cutout"])
        _ = advance(engine, &t, 1)
    }
}
