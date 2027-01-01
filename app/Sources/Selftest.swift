import AppKit

/// `Brimsy --selftest <Ordner> [--lang de|en|es|nl|fr]`: spielt die Testliste ohne
/// Fenster durch. Jedes Ereignis kommt dort herein, wo die Dienste des Macs es
/// an die Brücke geben; geprüft werden ihr Zustand und das gezeichnete Bild,
/// die Zeit ist vorgegeben. Daten, Hooks und Zwischenablage liegen in einem
/// eigenen Ordner.
enum Selftest {
    struct Check {
        var point: Int
        var what: String
        var expected: String
        var seen: String
        var ok: Bool
    }

    static let titles = [
        "Lautstärke", "Nicht stören", "Fällige Aufgabe", "Dateien in die Ablage", "Fokus und Kaffee",
        "Netz und Controller", "Aufwachen", "KI-Helfer", "Einstellungen und „Was ist neu“",
        "Kamera und Mikrofon", "Gegenprobe „Ruhig“ und alte Einstellungen", "Rex-Terminal hell und dunkel",
        "Fast voll", "Zum Fenster einer Session", "Ein Helfer zuerst", "Mehrere Player", "Mikrofon stumm", "Einstellungsdatei",
        "Kalender und Termin", "Geschlossen versteckt", "Auf den anderen Bildschirm",
        "Foto vom Bildschirmfoto", "Tour für neue Nutzer", "Foto ohne Seite Zwischenablage", "Helfer neben dem Song",
        "Wecker-Meldung",
    ]

    static var checks: [Check] = []
    static var strips: [Int: [(String, CGImage)]] = [:]
    static var point = 0
    /// Ergebnis, Hinweisliste oder ein Bild ließ sich nicht schreiben.
    static var writeFailed = false
    static var sand = URL(fileURLWithPath: NSTemporaryDirectory())

    static func check(_ what: String, _ expected: String, _ seen: String, _ ok: Bool) {
        checks.append(Check(point: point, what: what, expected: expected, seen: seen, ok: ok))
        if !ok { print("FEHLER \(point) \(what): erwartet \(expected), gesehen \(seen)") }
    }

    /// Ein fehlender Schreibvorgang lässt den Lauf scheitern.
    static func written(_ name: String, _ ok: Bool) {
        if !ok {
            writeFailed = true
            print("FEHLER beim Schreiben: \(name)")
        }
    }

    static func picture(_ label: String, _ image: CGImage?) {
        if let image { strips[point, default: []].append((label, image)) }
    }

    static func run(into dir: URL) -> Int32 {
        let started = Date()
        MacServices.offline = true
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        written(dir.path, (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil)
        sand = fm.temporaryDirectory.appendingPathComponent("brimsy-selftest-\(getpid())")
        written(sand.path, (try? fm.createDirectory(at: sand, withIntermediateDirectories: true)) != nil)
        defer { try? fm.removeItem(at: sand) }
        setenv("HOME", sand.path, 1)
        setenv("BRIMSY_PASTEBOARD", "de.keks.brimsy.selftest", 1)

        let points: [() -> Void] = [volume, doNotDisturb, task, files, focus, network, wake, helpers,
                                    settings, calls, quiet, rex, nearlyFull, doors, several, players, microphone, settingsFile, calendar, closedHidden, followScreens, snipPhoto, newUserTour, snipWithoutClipboard, helperBesideSong, alarm]
        for (i, run) in points.enumerated() {
            point = i + 1
            let before = checks.count, t = Date()
            autoreleasepool { run() }
            let own = checks[before...]
            print(String(format: "%2d %@: %d/%d (%.1f s)", point, titles[i], own.filter(\.ok).count, own.count, -t.timeIntervalSinceNow))
            fflush(stdout)
        }
        report(dir, seconds: -started.timeIntervalSinceNow)
        return checks.allSatisfy(\.ok) && !writeFailed ? 0 : 1
    }

    private static func report(_ dir: URL, seconds: Double) {
        let failed = checks.filter { !$0.ok }.count
        var md = "# Selbsttest\n\n\(checks.count - failed) von \(checks.count) Prüfungen bestanden, "
            + String(format: "%.0f s. ", seconds) + "Sprache der Notch: \(Shots.language).\n\n"
            + "| Punkt | Prüfung | erwartet | gesehen | bestanden |\n| --- | --- | --- | --- | --- |\n"
        let cell = { (s: String) in s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
        for c in checks {
            md += "| \(c.point) \(titles[c.point - 1]) | \(cell(c.what)) | \(cell(c.expected)) | \(cell(c.seen)) | \(c.ok ? "ja" : "**NEIN**") |\n"
        }
        md += "\nBildstreifen je Punkt: `punkt-NN.png`, alle zusammen: `uebersicht.png`.\n"
        for (name, text) in [("ergebnis.md", md), ("nur-mit-hardware.md", hardware)] {
            written(name, (try? text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)) != nil)
        }
        var overview: [[(String, CGImage)]] = []
        for (n, row) in strips.sorted(by: { $0.key < $1.key }) {
            let cellSize = CGSize(width: row.map { CGFloat($0.1.width) }.max() ?? 1,
                                  height: (row.map { CGFloat($0.1.height) }.max() ?? 1) + 16)
            let lines = stride(from: 0, to: row.count, by: 4).map { Array(row[$0..<min($0 + 4, row.count)]) }
            let name = String(format: "punkt-%02d", n)
            written(name, Shots.save(Shots.grid(lines, cell: cellSize, scale: 1), dir, name))
            overview.append(row.prefix(4).map { ("\(n) \($0.0)", $0.1) })
        }
        let all = overview.flatMap { $0 }
        let cellSize = CGSize(width: all.map { CGFloat($0.1.width) }.max() ?? 1,
                              height: (all.map { CGFloat($0.1.height) }.max() ?? 1) + 16)
        written("uebersicht", Shots.save(Shots.grid(overview, cell: cellSize, scale: 1), dir, "uebersicht"))
        print("\(checks.count - failed)/\(checks.count) bestanden, " + String(format: "%.1f s", seconds))
    }

    static let hardware = """
        # Nur mit echter Hardware

        - Eine Datei mit der Maus über die Notch ziehen und loslassen.
        - Netz wirklich trennen (Stecker, WLAN aus) und wieder verbinden.
        - Den Mac schlafen legen: über 30 min (Gähnen erst nach dem Entsperren) und kurz.
        - Einen Controller verbinden.
        - Einen echten Anruf: Kamera und Mikrofon gehen an.
        - Lautstärke mit den Tasten ändern, und „Nicht stören“ und Timer per Tastenkürzel.
        - Ladegerät einstecken (Mac mit Akku).
        - Ein echtes Rex-Terminal öffnen und den Mac zwischen hell und dunkel wechseln.
        - Die Frage nach dem Start beim Anmelden: das Gesicht folgt der Maus.

        """
}

/// Eine frische Brücke mit eigenem Ordner und vorgegebener Zeit.
final class Stage {
    let home: URL
    let engine: Engine
    let bar: BarController
    private(set) var frame = BrimsyFrame()
    private(set) var time: Double
    private let start: Double
    /// Heute um zwölf: fern von Mitternacht und der Nachtruhe.
    let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    /// Was seit dem letzten `forget` zu sehen war.
    private(set) var seen: [String: Set<String>] = [:]
    private static var count = 0

    /// `data` und `settingsFile` liegen schon da, wenn die Brücke startet.
    init(_ settings: [String: Any] = [:], data: ((Date) -> [String: Any])? = nil, settingsFile: [String: Any]? = nil, mood: String? = "Playful") {
        Stage.count += 1
        start = Double(Stage.count) * 100_000
        time = start
        home = Selftest.sand.appendingPathComponent("p\(Stage.count)")
        let fm = FileManager.default
        for sub in ["claude/projects", "codex/sessions"] {
            try? fm.createDirectory(at: home.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        setenv("CODEX_HOME", home.appendingPathComponent("codex").path, 1)
        if let data { Shots.json(data(noon), home.appendingPathComponent("data.json")) }
        if let settingsFile { Shots.json(settingsFile, home.appendingPathComponent("settings.json")) }
        engine = Shots.engine(now: start)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        bar = BarController(engine: engine, driven: true)
        engine.command(["cmd": "appearance", "dark": true])
        if settingsFile == nil {
            var all: [String: Any] = ["mascot": true, "mascot_tint": Stage.figureTint, "mascot_kind": Stage.figureKind, "autostart_asked": true,
                                      "pages": ["devices": true, "shelf": true, "todo": true, "water": false, "pomodoro": true]]
            all.merge(settings) { _, b in b }
            engine.command(["cmd": "set", "settings": all])
            if let mood { engine.command(["cmd": "mood", "mood": mood]) }
        }
    }

    /// Die echte Zeit läuft mit: vor einem Befehl stellt die Brücke ihre Uhr
    /// um sie nach, und das nächste Bild darf nicht davor liegen.
    private var drawn = CACurrentMediaTime()

    private var wall: Double { noon.timeIntervalSince1970 + (time - start) }

    private func draw() {
        let real = CACurrentMediaTime()
        time += real - drawn
        drawn = real
        frame = bar.step(now: time, idle: 0, wall: wall)
        bar.services.run()
        let probe = engine.probe()
        for key in ["scene", "visit", "peek", "hud"] {
            if let v = probe[key] as? String, !v.isEmpty { seen[key, default: []].insert(v) }
        }
    }

    /// `secs` Sekunden, so wie `BarController.schedule` sie weckte: mit
    /// Bewegung 60 Bilder je Sekunde, sonst nur zum nächsten Zeitpunkt.
    /// Zurück kommt, wie oft gezeichnet wurde.
    @discardableResult
    func run(_ secs: Double) -> Int {
        let end = time + secs
        var frames = 0
        draw()
        while time < end {
            let next = frame.fps > 0 ? time + 1.0 / 60 : frame.next_wake > 0 ? max(frame.next_wake, time + 1.0 / 60) : end
            time = min(next, end)
            draw()
            frames += 1
        }
        return frames
    }

    /// Die Uhr weiterstellen, ohne dazwischen zu zeichnen.
    func skip(_ secs: Double) {
        time += secs
        run(0.05)
    }

    /// `work` wartet oder malt: diese Zeit zählt nicht als vergangen, sonst
    /// liefe unter Last eine Meldung ab, während der Test nur wartet.
    func still(_ work: () -> Void) {
        work()
        drawn = CACurrentMediaTime()
        // Auch die Brücke zählt ab diesem Bild, nicht ab dem davor.
        draw()
    }

    /// Zur Ruhe kommen; der Gruß beim Start zählt nicht.
    func settle() {
        run(5)
        forget()
    }

    /// Vergisst, was schon zu sehen war (auch die abgelaufene Szene).
    func forget() { seen = [:] }

    func saw(_ key: String) -> Set<String> { seen[key] ?? [] }
    func now(_ key: String) -> String { engine.probe()[key] as? String ?? "" }
    func number(_ key: String) -> Double { engine.probe()[key] as? Double ?? 0 }
    func flag(_ key: String) -> Bool { engine.probe()[key] as? Bool ?? false }

    func image() -> CGImage { Shots.scene(engine, frame, scale: 1, canvas: CGSize(width: 560, height: 220))! }

    @discardableResult
    func snap(_ label: String) -> Data {
        let image = image()
        Selftest.picture(label, image)
        return Stage.bytes(image)
    }

    /// Die Figur trägt in den Szenen diese Farbe, die sonst nirgends vorkommt.
    static let figureTint = "Pink"
    /// Der Geist hat einen gefüllten Körper, anders als Michi nur mit Augen.
    static let figureKind = "Buh"

    /// Wie viele Pixel die Farbe der Figur haben (FF85BC): ohne Figur keine.
    static func figurePixels(_ image: CGImage) -> Int { pixels(image, near: 0xFF85BC, within: 40) }

    var bytes: Data { Stage.bytes(image()) }
    /// Wie viele Pixel das Orange des Mikrofon-Punkts haben.
    var orange: Int { Stage.pixels(image(), near: 0xFF9F0A, within: 40) }
    /// Pixel, deren Farbe höchstens `within` (Summe der drei Kanäle) von `rgb` abweicht.
    static func pixels(_ image: CGImage, near rgb: UInt32, within: Int) -> Int {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return 0 }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let want = [Int(rgb >> 16 & 0xFF), Int(rgb >> 8 & 0xFF), Int(rgb & 0xFF)]
        var n = 0
        for i in stride(from: 0, to: w * h * 4, by: 4) where p[i + 3] > 200 {
            if abs(Int(p[i]) - want[0]) + abs(Int(p[i + 1]) - want[1]) + abs(Int(p[i + 2]) - want[2]) <= within { n += 1 }
        }
        return n
    }
    static func bytes(_ image: CGImage) -> Data { image.dataProvider?.data as Data? ?? Data() }

    /// Am Ende steht alles: keine Bewegung, höchstens ein Wecker je Sekunde,
    /// dasselbe Bild.
    func expectRest(_ label: String, like before: Data? = nil) {
        run(1)
        let first = bytes
        let frames = run(3)
        let still = frame.fps == 0 && frames <= 4 && bytes == first
        Selftest.check("\(label): danach Ruhe", "keine Bewegung, gleiches Bild",
                       "fps \(Int(frame.fps)), \(frames)× geweckt, Bild \(bytes == first ? "gleich" : "anders")", still)
        if let before {
            Selftest.check("\(label): wie vorher", "Bild wie vor dem Ereignis", first == before ? "gleich" : "anders", first == before)
        }
    }

    func click(_ x: CGFloat, _ y: CGFloat) {
        let p = CGPoint(x: x, y: y)
        engine.pointer(2, p)
        engine.pointer(3, p)
    }
}
