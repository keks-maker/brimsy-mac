import AppKit

/// Die Punkte der Testliste, die durch die Notch gehen.
extension Selftest {
    static func list(_ set: Set<String>) -> String {
        set.isEmpty ? "nichts" : set.sorted().joined(separator: ", ")
    }

    /// Die Szene ist da, die Figur ist gezeichnet, das Bild bewegt sich.
    private static func scene(_ s: Stage, _ name: String, _ label: String, against before: Data) {
        let now = s.now("scene"), shown = s.image(), image = Stage.bytes(shown)
        picture(label, shown)
        let figure = Stage.figurePixels(shown)
        s.run(0.12)
        let moves = s.bytes != image
        check(label, "Szene \(name), Figur gezeichnet, Bild geändert und in Bewegung",
              "Szene \(now.isEmpty ? "keine" : now), \(figure) Pixel Figur, Bild \(image == before ? "gleich" : "anders"), \(moves ? "bewegt" : "steht")",
              now == name && figure >= figureMinimum && image != before && moves)
    }

    /// Kleinste Zahl Pixel in der Farbe der Figur, mit der sie als gezeichnet gilt.
    static let figureMinimum = 20

    /// Dieselbe Anzeige ohne Figur hat keines dieser Pixel: die Probe misst wirklich sie.
    private static func withoutFigure() {
        let s = Stage(["mascot": false])
        s.settle()
        s.bar.services.audio.onVolume(0.5, false)
        s.run(5)
        s.bar.services.audio.onVolume(0.97, false)
        s.run(0.8)
        let n = Stage.figurePixels(s.image())
        check("Gegenprobe ohne Figur", "kein Pixel in der Farbe der Figur", "\(n)", n == 0 && s.now("hud").hasPrefix("Volume"))
    }

    static func volume() {
        let s = Stage()
        let audio = s.bar.services.audio
        s.settle()
        let rest = s.snap("Ruhe")
        audio.onVolume(0.5, false)
        s.settle()
        s.forget()
        audio.onVolume(0.97, false)
        s.run(0.8)
        scene(s, "Blast", "97 %: umgeblasen", against: rest)
        let since = s.number("scene_at")
        audio.onVolume(0.93, false)
        s.run(0.3)
        check("weiter zwischen 90 und 100 %", "kein Neustart der Szene",
              s.number("scene_at") == since ? "gleiche Szene" : "neu begonnen", s.number("scene_at") == since)
        s.run(6)
        s.expectRest("laut", like: rest)
        audio.onVolume(0.93, true)
        s.run(0.5)
        scene(s, "Mute", "stumm", against: rest)
        s.run(6)
        audio.onVolume(0.4, false)
        s.settle()
        audio.onVolume(0, false)
        s.run(0.5)
        scene(s, "Mute", "0 %", against: rest)
        s.run(6)
        s.expectRest("0 %", like: rest)
        withoutFigure()

        // 30 → 60 % sieht aus wie bei einer Figur, die nie eine Szene hatte.
        let quiet = Stage()
        quiet.settle()
        quiet.bar.services.audio.onVolume(0.3, false)
        quiet.run(5)
        quiet.bar.services.audio.onVolume(0.6, false)
        quiet.run(0.8)
        quiet.snap("30 → 60 %")
        check("30 → 60 %", "Anzeige ohne Szene", "Anzeige \(quiet.now("hud")), Szene \(list(quiet.saw("scene")))",
              quiet.now("hud").hasPrefix("Volume") && quiet.saw("scene").isEmpty)
        quiet.run(5)
        quiet.expectRest("30 → 60 %")
    }

    static func doNotDisturb() {
        let s = Stage()
        s.settle()
        let rest = s.snap("Ruhe")
        s.bar.hotkeys.onAction("dnd")
        s.run(0.5)
        scene(s, "Mask", "an: Schlafmaske", against: rest)
        check("„Nicht stören“ an", "eingeschaltet", s.flag("dnd") ? "an" : "aus", s.flag("dnd"))
        s.run(6)
        s.expectRest("Schlafmaske")
        let dnd = s.bytes
        s.bar.services.audio.onVolume(0.5, false)
        s.run(3)
        s.bar.services.audio.onVolume(0.7, false)
        s.run(0.8)
        let shown = s.snap("Lautstärke trotzdem")
        check("Lautstärke bei „Nicht stören“", "Anzeige kommt", s.now("hud").isEmpty ? "keine" : s.now("hud"),
              s.now("hud").hasPrefix("Volume") && shown != dnd)
        s.settle()
        s.expectRest("Lautstärke", like: dnd)
    }

    /// Zwei Aufgaben, vor einer Minute fällig.
    private static func due(_ noon: Date) -> [String: Any] {
        let day = Agenda.day(noon, Calendar.current)
        return ["version": 3, "todo": ["tasks": [1, 2].map {
            ["id": $0, "title": Shots.s("Aufgabe \($0)", "Task \($0)"), "list": 1, "note": "", "date": day, "time": 12 * 60 - 1]
        }, "next_id": 3]]
    }

    /// Die Knöpfe „Später“ und „Fertig“ der Meldung (`draw_task_peek`).
    private static func answer(_ s: Stage, later: Bool) {
        s.click(CGFloat(s.frame.w) / 2 + 340 / 2 - (later ? 93 : 33), 30)
    }

    static func task() {
        let s = Stage(data: due)
        s.run(1.6)
        let alarm = s.snap("fällig: Wecker")
        check("fällige Aufgabe", "Meldung der Aufgabe mit Wecker", "\(s.now("peek")), Szene \(s.now("scene"))",
              s.now("peek") == "Task(1)" && s.now("scene") == "Alarm")
        answer(s, later: true)
        s.run(0.7)
        scene(s, "Later", "„Später“ gähnt", against: alarm)
        check("„Später“", "Antwort in der Meldung", s.now("peek"), s.now("peek").hasPrefix("TaskTold") && s.now("peek").contains("done: false"))
        // Der Zeiger bleibt, wo er geklickt hat.
        s.run(4)
        check("„Später“ bei ruhender Maus", "Antwort ist gegangen", s.now("peek").isEmpty ? "keine Meldung" : s.now("peek"),
              !s.now("peek").hasPrefix("TaskTold"))
        s.run(2)
        let second = s.bytes
        check("die zweite Aufgabe", "Task(2)", s.now("peek"), s.now("peek") == "Task(2)")
        s.forget()
        answer(s, later: false)
        s.run(0.7)
        scene(s, "Ticked", "„Fertig“ zwinkert", against: second)
        s.engine.pointer(1)
        s.run(8)
        check("noch eine offen", "nicht gefeiert", list(s.saw("visit")), !s.saw("visit").contains("AllDone"))
        // Die verschobene meldet sich wieder und ist dann die letzte.
        s.skip(11 * 60)
        s.run(1.6)
        check("nach dem Verschieben", "Task(1) meldet sich wieder", s.now("peek"), s.now("peek") == "Task(1)")
        s.forget()
        answer(s, later: false)
        s.engine.pointer(1)
        var cheered = Data()
        for _ in 0..<40 where cheered.isEmpty {
            s.run(0.25)
            if s.now("visit") == "AllDone" {
                s.run(0.6)
                cheered = s.snap("letzte Aufgabe gefeiert")
            }
        }
        check("letzte Aufgabe des Tages", "Besuch AllDone", list(s.saw("visit")), !cheered.isEmpty)
        s.run(8)
        s.expectRest("Aufgaben")
        liquidReminder()
    }

    /// Die Erinnerung im Stil Liquid: ganz zu sehen, und wer die Notch selbst
    /// öffnet, bekommt sie nach dem Schließen wieder.
    private static func liquidReminder() {
        let s = Stage(["style": "Liquid"], data: due)
        s.run(3)
        s.snap("Erinnerung, Liquid Glass")
        check("Erinnerung in Liquid Glass", "Task(1) auf Glas", "\(s.now("peek")), Glas \(s.frame.glass)",
              s.now("peek") == "Task(1)" && s.frame.glass == 2)
        s.engine.command(["cmd": "open", "on": true])
        s.run(1)
        s.engine.command(["cmd": "open", "on": false])
        s.run(1)
        check("geöffnet und geschlossen", "Task(1) ist wieder da", s.now("peek"), s.now("peek") == "Task(1)")
        let shown = NSApplication.shared.windows.filter { $0 is BarPanel && $0.isVisible }.count
        check("keine zweite Notch am Bildschirm", "0 Fenster", "\(shown) Fenster", shown == 0)
    }

    static func files() {
        let s = Stage()
        let file = s.home.appendingPathComponent(Shots.s("Angebot.pdf", "Quote.pdf"))
        try? Data("x".utf8).write(to: file)
        s.settle()
        let rest = s.snap("Ruhe")
        let accepted = s.bar.fileDrag("drag_enter", [file.path])
        s.run(1.2)
        let open = s.snap("offener Mund")
        check("Datei über der Notch", "Ziehen angenommen, Ablage offen, Bild geändert",
              "angenommen \(accepted), Seite \(s.now("page")), offen \(s.flag("expanded"))",
              accepted && s.flag("drop_zone") && s.flag("expanded") && s.now("page") == "Shelf" && open != rest)
        _ = s.bar.fileDrag("drop", [file.path])
        s.run(0.25)
        let gulp = s.snap("fällt hinein")
        check("losgelassen", "die Figur schluckt", s.flag("gulp") ? "schluckt" : "nichts", s.flag("gulp") && gulp != open)
        s.run(8)
        check("auf der Ablage", "1 Datei", "\(Int(s.number("shelf")))", s.number("shelf") == 1)
        s.expectRest("Ablage")
        s.engine.command(["cmd": "open", "on": true])
        s.engine.command(["cmd": "page", "page": "shelf"])
        s.run(2)
        s.snap("auf der Ablage")
    }

    static func focus() {
        let s = Stage(["pomodoro": ["open_on_end": false]])
        s.settle()
        let rest = s.snap("Ruhe")
        s.forget()
        s.bar.hotkeys.onAction("timer")
        s.run(0.5)
        scene(s, "Focus", "Fokus beginnt", against: rest)
        s.run(6)
        s.forget()
        s.skip(25 * 60)
        var coffee = false
        for _ in 0..<60 where !coffee {
            s.run(0.25)
            if s.now("visit") == "Break" {
                s.run(0.7)
                s.snap("Kaffee zur Pause")
                coffee = true
            }
        }
        check("Ende des Fokus", "Besuch Break (Kaffee)", "Besuche \(list(s.saw("visit")))", coffee)
        s.run(10)
        s.expectRest("Pause")
    }

    /// Das Ende von Timer, Fokus und Pause: die Meldung mit ihren Knöpfen,
    /// die Notch bleibt zu.
    static func alarm() {
        func told(_ s: Stage, _ kind: String, _ label: String) {
            for _ in 0..<60 where s.now("peek") != kind { s.run(0.25) }
            s.run(1.2)
            s.snap(label)
            check(label, "Meldung \(kind), Notch zu", "\(s.now("peek")), offen \(s.flag("expanded"))",
                  s.now("peek") == kind && !s.flag("expanded"))
        }
        let timer = Stage()
        timer.settle()
        timer.engine.command(["cmd": "timer_start", "minutes": 1])
        timer.run(0.5)
        timer.skip(60)
        told(timer, "TimerOver", "Wecker: Timer")

        let s = Stage()
        s.settle()
        s.bar.hotkeys.onAction("timer")
        s.run(6)
        s.skip(25 * 60)
        told(s, "PhaseOver", "Wecker: Fokus-Ende")
        s.engine.command(["cmd": "dismiss"])
        s.run(1)
        s.skip(5 * 60)
        told(s, "PhaseOver", "Wecker: Pausen-Ende")
    }

    static func network() {
        let s = Stage()
        let net = s.bar.services.network
        s.settle()
        net.onChange(true, true)
        s.run(3)
        let rest = s.snap("Ruhe")
        s.forget()
        net.onChange(false, false)
        for (online, name, label) in [(false, "Offline", "Netz weg"), (true, "Online", "Netz wieder da")] {
            if online { net.onChange(true, true) }
            var found = false
            for _ in 0..<60 where !found {
                s.run(0.25)
                found = s.now("scene") == name && !s.now("peek").isEmpty
            }
            s.run(0.6)
            let image = s.snap(label)
            check(label, "Meldung mit Szene \(name)", "\(s.now("peek")), Szene \(s.now("scene"))",
                  found && s.now("peek").contains("online: \(online)") && image != rest)
            // Nach dem Auftritt der Figur steht der Text, so breit wie er ist.
            s.run(1.4)
            if !s.now("peek").isEmpty { s.snap("\(label), mit Text") }
            s.run(6)
        }
        s.expectRest("Netz", like: rest)
        s.forget()
        s.bar.services.gear.onNotice(["cmd": "gear", "id": "aa-bb", "name": "Controller", "kind": "gamepad", "connected": true])
        s.run(0.8)
        scene(s, "Pad", "Controller verbunden", against: rest)
        // Dieselben Meldungen ohne Figur: der Text steht sofort.
        let plain = Stage(["mascot": false])
        plain.settle()
        plain.bar.services.network.onChange(true, true)
        plain.run(3)
        plain.bar.services.network.onChange(false, false)
        for _ in 0..<60 where plain.now("peek").isEmpty { plain.run(0.25) }
        plain.run(0.6)
        plain.snap("Netz weg, ohne Figur")
        plain.run(6)
        plain.bar.services.gear.onNotice(["cmd": "gear", "id": "aa-bb", "name": "Kabelloser Controller der Wohnzimmerkonsole", "kind": "gamepad", "connected": true])
        plain.run(0.8)
        plain.snap("langer Name")
        s.run(8)
        s.expectRest("Controller", like: rest)
    }

    /// Schlafen und aufwachen auf den Wegen der Meldungen von macOS.
    private static func sleep(_ s: Stage, secs: Double) {
        // Nur der Beginn zählt: die Meldung des Macs danach ändert ihn nicht.
        s.engine.command(["cmd": "sleep", "ago": secs])
        s.bar.willSleep()
        s.bar.woke()
    }

    static func wake() {
        let s = Stage()
        s.settle()
        let rest = s.snap("Ruhe")
        s.forget()
        s.bar.screenLocked()
        sleep(s, secs: 45 * 60)
        s.run(3)
        check("über 30 min, noch gesperrt", "nichts", list(s.saw("visit")), s.saw("visit").isEmpty)
        s.bar.screenUnlocked()
        s.run(1.1)
        let yawn = s.snap("entsperrt: Gähnen")
        check("über 30 min, entsperrt", "Besuch WakeUp, Bild geändert", list(s.saw("visit")),
              s.saw("visit") == ["WakeUp"] && yawn != rest)
        s.run(8)
        s.expectRest("Gähnen", like: rest)
        s.forget()
        sleep(s, secs: 5 * 60)
        s.run(3)
        let short = s.snap("nach 5 min")
        check("nach wenigen Minuten", "nichts", "Besuche \(list(s.saw("visit"))), Bild \(short == rest ? "gleich" : "anders")",
              s.saw("visit").isEmpty && short == rest)
    }

    /// Eine Hook-Meldung wie von Claude Code: `Brimsy --helper claude` mit dem
    /// JSON auf der Eingabe, über den Socket im Testordner.
    private static func hook(_ s: Stage, _ fields: String) -> Bool {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: Engine.exePath)
        helper.arguments = ["--helper", "claude"]
        helper.environment = ["HOME": s.home.path, "BRIMSY_HOME": s.home.path,
                              "CLAUDE_CONFIG_DIR": s.home.appendingPathComponent("claude").path]
        let input = Pipe()
        helper.standardInput = input
        helper.standardOutput = FileHandle.nullDevice
        do { try helper.run() } catch { return false }
        input.fileHandleForWriting.write(Data(#"{"session_id":"a","cwd":"/w/shop-api",\#(fields)}"#.utf8))
        try? input.fileHandleForWriting.close()
        helper.waitUntilExit()
        // Der Faden am Socket legt die Meldung für das nächste Bild ab.
        Thread.sleep(forTimeInterval: 0.2)
        return helper.terminationStatus == 0
    }

    static func helpers() {
        let s = Stage()
        let listens = s.engine.listen()
        check("Socket im Testordner", "hört", listens ? "hört" : "belegt", listens)
        s.engine.command(["cmd": "link", "helper": "claude", "on": true])
        // Die Meldung zeigt die Figur, wenn der Helfer seine eigene hat; und
        // sie kommt hier auch nach kurzer Arbeit.
        s.engine.command(["cmd": "agent_mascot", "helper": "claude", "on": true, "kind": Stage.figureKind, "tint": Stage.figureTint])
        s.engine.command(["cmd": "set", "settings": ["agents": ["done_after_s": 0]]])
        s.settle()
        var ran = hook(s, #""hook_event_name":"UserPromptSubmit""#)
        s.run(6)
        for (fields, name, label) in [(#""hook_event_name":"Stop""#, "Cheer", "fertig: Jubel"),
                                      (#""hook_event_name":"Notification","notification_type":"permission_prompt""#, "Nudge", "wartet: Anstupsen")] {
            let before = s.bytes
            s.forget()
            ran = hook(s, fields) && ran
            s.run(0.8)
            scene(s, name, label, against: before)
            s.run(14)
            s.engine.command(["cmd": "dismiss"])
            s.run(4)
        }
        // Solange die Sitzung wartet, bleibt ihre Figur in Bewegung.
        ran = hook(s, #""hook_event_name":"SessionEnd""#) && ran
        s.run(12)
        check("Helfer-Aufruf", "beendet mit 0", ran ? "0" : "Fehler", ran)
        s.expectRest("Helfer")
    }

    static func calls() {
        let s = Stage()
        let calls = s.bar.services.calls
        s.settle()
        calls.onChange(false, false, true)
        s.run(1)
        let rest = s.snap("Ruhe")
        for (camera, mic, moment, label) in [(false, true, "OnMic", "Mikrofon: Lauschen"), (true, true, "OnCamera", "Kamera: Zwinkern")] {
            s.forget()
            calls.onChange(camera, mic, false)
            s.run(0.9)
            let image = s.snap(label)
            check(label, "Besuch \(moment), Bild geändert", list(s.saw("visit")), s.saw("visit") == [moment] && image != rest)
            s.run(8)
            check("\(label): Punkt des Mikrofons", mic ? "orange" : "keiner", "\(s.orange) Pixel", (s.orange > 0) == mic)
            s.expectRest(label)
            calls.onChange(false, false, false)
            s.run(1)
            check("\(label): wie vorher", "Bild wie vor dem Ereignis", s.bytes == rest ? "gleich" : "anders", s.bytes == rest)
        }
        let late = Stage()
        late.settle()
        let before = late.bytes
        late.bar.services.calls.onChange(true, true, true)
        late.run(2)
        let image = late.snap("lief schon")
        check("beim Start schon an", "kein Besuch, nur der Punkt",
              "Besuche \(list(late.saw("visit"))), Bild \(image == before ? "gleich" : "anders"), \(late.orange) Pixel",
              late.saw("visit").isEmpty && image != before && late.orange > 0)
    }

    static func quiet() {
        let s = Stage(mood: "Quiet")
        s.settle()
        s.bar.services.calls.onChange(false, false, true)
        s.forget()
        s.bar.services.audio.onVolume(0.5, false)
        s.run(3)
        s.bar.services.audio.onVolume(0.97, false)
        s.run(0.8)
        s.snap("Ruhig: 97 %")
        s.run(4)
        s.bar.services.calls.onChange(true, true, false)
        s.run(3)
        sleep(s, secs: 45 * 60)
        s.run(3)
        check("Ruhig: laut, Kamera, Aufwachen", "keine Szene, kein Besuch",
              "Szenen \(list(s.saw("scene"))), Besuche \(list(s.saw("visit")))", s.saw("scene").isEmpty && s.saw("visit").isEmpty)
        s.expectRest("Ruhig")

        let t = Stage(data: due, mood: "Quiet")
        t.run(1.6)
        let first = t.now("peek")
        t.snap("Ruhig: fällig")
        answer(t, later: false)
        t.run(0.05)
        t.snap("Ruhig: nach „Fertig“")
        check("Ruhig: „Fertig“", "Meldung sofort weg, keine Antwort", "\(first) → \(t.now("peek").isEmpty ? "keine" : t.now("peek"))",
              first == "Task(1)" && !t.now("peek").hasPrefix("TaskTold") && t.now("peek") != "Task(1)" && t.saw("scene").isEmpty)
        oldSettings()
    }

    /// Eine Datei, wie 0.10.0 sie schrieb: ohne den Schalter für Kamera und Mikrofon.
    private static func oldSettings() {
        let old: [String: Any] = [
            "mascot": true, "autostart_asked": true, "mascot_mood": "Normal", "mascot_kind": "Michi", "dnd": false,
            "mascot_own": ["celebrates": true, "worries": true, "notices": true, "lingers": true,
                           "petted": false, "music": false, "keys": false],
            "scale": 1.2, "pages": ["shelf": true, "water": false], "todo": ["snooze_min": 15],
            "huds": ["volume": false], "shortcuts": ["dnd": "Ctrl+Alt+N"],
        ]
        let s = Stage(settingsFile: old)
        s.run(1)
        let loaded = s.engine.state()["settings"] as? [String: Any] ?? [:]
        var lost: [String] = []
        func compare(_ a: [String: Any], _ b: [String: Any], _ path: String) {
            for (key, value) in a {
                if let inner = value as? [String: Any] {
                    compare(inner, b[key] as? [String: Any] ?? [:], path + key + ".")
                } else if let found = b[key] as? NSObject, let value = value as? NSObject {
                    // Zahlen mit Komma kommen mit der Genauigkeit der Brücke zurück.
                    let same = (value as? NSNumber).flatMap { v in (found as? NSNumber).map { abs(v.doubleValue - $0.doubleValue) < 1e-4 } }
                    if !(same ?? (found == value)) { lost.append("\(path)\(key)=\(found)") }
                } else {
                    lost.append("\(path)\(key) fehlt")
                }
            }
        }
        compare(old, loaded, "")
        let problem = s.engine.state()["problem"] as? String
        check("Einstellungsdatei von 0.10.0", "lädt ohne Meldung, alle Werte bleiben",
              problem ?? (lost.isEmpty ? "unverändert" : lost.joined(separator: ", ")), lost.isEmpty && problem == nil)
    }
}
