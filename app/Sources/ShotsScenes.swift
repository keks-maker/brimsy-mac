import AppKit

/// Die Szenen der Figur (Brimsy 0.11.0), jede etwa mitten in ihrer Bewegung.
extension Shots {
    static func figureScenes(_ home: URL, _ dir: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("BRIMSY_HOME", home.path, 1)
        // Eine Aufgabe, die gerade fällig geworden ist.
        let calendar = Calendar.current
        let now = calendar.dateComponents([.hour, .minute], from: Date())
        let due = max(0, (now.hour ?? 0) * 60 + (now.minute ?? 0) - 1)
        json(["version": 3, "todo": ["tasks": [["id": 1, "title": s("Rechnung bezahlen", "Pay the invoice"), "list": 1, "note": "",
                                                "date": Agenda.day(Date(), calendar), "time": due]], "next_id": 2]],
             home.appendingPathComponent("data.json"))
        let engine = engine(now: 20000)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        engine.command(["cmd": "set", "settings": ["mascot": true, "autostart_asked": true,
                                                    "pages": ["devices": true, "shelf": true, "todo": true, "water": false]]])
        engine.command(["cmd": "mood", "mood": "Playful"])
        var t = 20000.0
        var rows: [(String, CGImage)] = []
        let size = CGSize(width: 800, height: 340)
        let take = { (name: String, f: BrimsyFrame) in
            if let image = scene(engine, f, canvas: size) { rows.append((name, image)) }
        }
        // Die fällige Aufgabe, und was die Figur zu „Erledigt“ sagt.
        let f = advance(engine, &t, 1.4)
        take("aufgabe", f)
        let done = CGPoint(x: CGFloat(f.w) / 2 + 340 / 2 - 33, y: 30)
        engine.pointer(2, done)
        engine.pointer(3, done)
        engine.pointer(1)
        take("erledigt", advance(engine, &t, 0.7))
        _ = advance(engine, &t, 5)

        // Warten, bis die Meldung oder Anzeige da ist, dann `after` Sekunden.
        let shot = { (name: String, after: Double) in
            var f = advance(engine, &t, 0.1)
            for _ in 0..<40 where f.body_h < 34 { f = advance(engine, &t, 0.25) }
            take(name, advance(engine, &t, after))
            engine.command(["cmd": "dismiss"])
            _ = advance(engine, &t, 4)
        }
        let send = { (command: [String: Any]) in engine.command(command) }
        let volume = { (level: Double, muted: Bool) in send(["cmd": "volume", "level": level, "muted": muted]) }
        volume(0.5, false)
        _ = advance(engine, &t, 2)
        volume(0.97, false)
        shot("laut", 0.9)
        volume(0.97, true)
        shot("stumm", 1.2)
        send(["cmd": "action", "name": "dnd"])
        shot("nicht-stoeren", 1.0)
        send(["cmd": "action", "name": "dnd"])
        shot("wieder-da", 0.8)
        send(["cmd": "gear", "id": "aa-bb", "name": "Controller", "kind": "gamepad", "connected": true])
        shot("controller", 0.5)
        let power = { (percent: Int, ac: Bool) in
            send(["cmd": "power", "percent": percent, "has_battery": true, "ac_online": ac, "charging": ac && percent < 100])
        }
        power(40, false)
        power(40, true)
        shot("ladegeraet", 0.5)
        power(100, false)
        _ = advance(engine, &t, 4)
        power(100, true)
        shot("voll", 0.5)
        send(["cmd": "network", "online": true, "wifi": "Wi-Fi"])
        send(["cmd": "network", "online": false])
        shot("netz-weg", 1.2)
        send(["cmd": "network", "online": true, "wifi": "Wi-Fi"])
        shot("netz-da", 0.7)
        send(["cmd": "devices", "readings": [["id": "m", "name": "MX Master 3", "kind": "mouse", "percent": 9]]])
        shot("akku-knapp", 1.4)
        // Ablage: die Figur wartet mit offenem Mund, dann schluckt sie.
        let file = home.appendingPathComponent(s("Angebot.pdf", "Quote.pdf"))
        try? Data("x".utf8).write(to: file)
        send(["cmd": "drag_enter", "paths": [file.path]])
        take("ablage-offen", advance(engine, &t, 1.2))
        send(["cmd": "drop", "paths": [file.path]])
        take("ablage-schluckt", advance(engine, &t, 0.25))
        send(["cmd": "open"])
        _ = advance(engine, &t, 3)
        // Besuche: Kamera und Mikrofon.
        send(["cmd": "in_use", "camera": false, "mic": false, "first": true])
        send(["cmd": "in_use", "camera": false, "mic": true, "first": false])
        take("mikrofon", advance(engine, &t, 1.0))
        _ = advance(engine, &t, 6)
        send(["cmd": "in_use", "camera": true, "mic": true, "first": false])
        take("kamera", advance(engine, &t, 1.0))

        let pairs = stride(from: 0, to: rows.count, by: 3).map { Array(rows[$0..<min($0 + 3, rows.count)]) }
        write(grid(pairs, cell: CGSize(width: 400, height: 176), scale: 2), dir, "szenen")
    }
}
