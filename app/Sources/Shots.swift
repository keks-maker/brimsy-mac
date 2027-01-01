import AppKit
import SwiftUI

/// `Brimsy --shots <Ordner>`: rendert die Flächen zu PNGs, ohne Fenster und
/// mit einem eigenen Ordner für alle Daten.
enum Shots {
    /// `--lang de|en|es|nl|fr|zh`: die Oberfläche in dieser Sprache; die
    /// Beispielinhalte sind außer auf Deutsch englisch.
    static var language = "de"
    static var english: Bool { language != "de" }
    static func s(_ de: String, _ en: String) -> String { english ? en : de }
    /// Die Sprache in der Schreibweise der Einstellungen ("Es").
    static var code: String { language.capitalized }
    static var locale: String {
        ["en": "en-US", "es": "es-ES", "nl": "nl-NL", "fr": "fr-FR", "zh": "zh-CN"][language] ?? "de-DE"
    }
    static func choose(_ lang: String?) {
        language = lang.flatMap { ["de", "en", "es", "nl", "fr", "zh"].contains($0) ? $0 : nil } ?? "de"
    }

    static func engine(now: Double) -> Engine {
        Engine(exe: Engine.exePath, lang: locale, twelveHours: language == "en", now: now)
    }

    /// Das Extra ist ab Werk aus; die Bilder der Sessions zeigen es.
    static func showExtras(_ engine: Engine) {
        engine.command(["cmd": "keep_done", "on": true])
    }

    static func run(into dir: URL) {
        MacServices.offline = true
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let sand = fm.temporaryDirectory.appendingPathComponent("brimsy-shots-\(getpid())")
        defer { try? fm.removeItem(at: sand) }
        sandbox(sand)
        let engine = engine(now: 1000)
        engine.setMaxWidth(266)
        figures(engine, dir)
        var t = 1000.0
        bars(engine, dir, &t)
        agentsPage(engine, dir, &t)
        pages(sand.appendingPathComponent("seiten"), dir)
        sessions(sand.appendingPathComponent("sitzungen"), dir)
        progress(sand.appendingPathComponent("fortschritt"), dir)
        rex(sand.appendingPathComponent("rex"), dir)
        sessionNames(sand.appendingPathComponent("namen"), dir)
        looks(sand.appendingPathComponent("looks"), dir)
        songAndPlayers(sand.appendingPathComponent("player"), dir)
        settings(engine, dir)
        updates(sand.appendingPathComponent("updates"), dir)
        figureScenes(sand.appendingPathComponent("szenen"), dir)
    }

    private static func sandbox(_ sand: URL) {
        let fm = FileManager.default
        for sub in ["claude/projects/p", "codex/sessions", "home"] {
            try? fm.createDirectory(at: sand.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        setenv("BRIMSY_HOME", sand.path, 1)
        setenv("CLAUDE_CONFIG_DIR", sand.appendingPathComponent("claude").path, 1)
        setenv("CODEX_HOME", sand.appendingPathComponent("codex").path, 1)
        setenv("BRIMSY_PASTEBOARD", "de.keks.brimsy.shots", 1)
        let now = Date()
        let iso = ISO8601DateFormatter()
        let at = iso.string(from: now.addingTimeInterval(-60))
        let claude = #"{"isSidechain":false,"type":"assistant","cwd":"/w/brimsy-mac","timestamp":"\#(at)","message":{"id":"m1","model":"claude-opus-5-6","usage":{"input_tokens":2000,"cache_creation_input_tokens":41000,"cache_read_input_tokens":96000,"output_tokens":8200}}}"#
        try? (claude + "\n").write(to: sand.appendingPathComponent("claude/projects/p/brimsy-mac.jsonl"), atomically: true, encoding: .utf8)
        let codex = """
        {"timestamp":"\(at)","payload":{"type":"session_meta","cwd":"/w/shop-api"}}
        {"timestamp":"\(at)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":90000},"last_token_usage":{"input_tokens":30000,"cached_input_tokens":12000,"output_tokens":4000,"total_tokens":212000},"model_context_window":272000},"rate_limits":{"primary":{"used_percent":22,"window_minutes":300,"resets_at":\(Int(now.timeIntervalSince1970) + 7000)},"secondary":{"used_percent":61,"window_minutes":10080,"resets_at":\(Int(now.timeIntervalSince1970) + 300000)}}}}
        """
        try? (codex + "\n").write(to: sand.appendingPathComponent("codex/sessions/rollout-1.jsonl"), atomically: true, encoding: .utf8)
        let limits = """
        {"cachedUsageUtilization":{"fetchedAtMs":\(Int(now.timeIntervalSince1970 * 1000)),"utilization":{"five_hour":{"utilization":47,"resets_at":"\(iso.string(from: now.addingTimeInterval(9000)))"},"seven_day":{"utilization":78,"resets_at":"\(iso.string(from: now.addingTimeInterval(250000)))"}}}}
        """
        try? limits.write(to: sand.appendingPathComponent("claude/.claude.json"), atomically: true, encoding: .utf8)
    }

    static func write(_ image: CGImage?, _ dir: URL, _ name: String) {
        _ = save(image, dir, name)
    }

    static func save(_ image: CGImage?, _ dir: URL, _ name: String) -> Bool {
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? data.write(to: dir.appendingPathComponent(name + ".png"))) != nil else { return false }
        print(name)
        return true
    }

    /// Mehrere Bilder als Raster auf grauem Grund.
    static func grid(_ rows: [[(String, CGImage)]], cell: CGSize, scale: CGFloat) -> CGImage? {
        let cols = rows.map(\.count).max() ?? 1
        let w = Int(cell.width * CGFloat(cols) * scale), h = Int(cell.height * CGFloat(rows.count) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.55, green: 0.6, blue: 0.68, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (y, row) in rows.enumerated() {
            for (x, item) in row.enumerated() {
                let origin = CGPoint(x: CGFloat(x) * cell.width * scale, y: CGFloat(rows.count - 1 - y) * cell.height * scale)
                let iw = CGFloat(item.1.width), ih = CGFloat(item.1.height)
                ctx.draw(item.1, in: CGRect(x: origin.x + (cell.width * scale - iw) / 2, y: origin.y + cell.height * scale - ih, width: iw, height: ih))
                (item.0 as NSString).draw(at: CGPoint(x: origin.x + 6, y: origin.y + 3),
                                          withAttributes: [.font: NSFont.systemFont(ofSize: 10 * scale), .foregroundColor: NSColor.black])
            }
        }
        NSGraphicsContext.current = nil
        return ctx.makeImage()
    }

    private static func figures(_ engine: Engine, _ dir: URL) {
        let states: [(String, UInt32, Double)] = [(s("ruhe", "idle"), 0, 0), (s("arbeitet", "working"), 1, 1.3), (s("schlaeft", "asleep"), 2, 0)]
        func one(_ kind: String, _ tint: String, _ state: UInt32, _ t: Double, _ scale: CGFloat) -> CGImage {
            engine.preview(kind: kind, tint: tint, state: state, t: t)
            return Renderer.image(engine.drawList(1), size: CGSize(width: 170, height: 34), scale: scale)!
        }
        let rows = mascotKinds.map { kind in states.map { (name, state, t) -> (String, CGImage) in
            ("\(kind.2) \(name)", one(kind.0, "Own", state, t, 4))
        } }
        write(grid(rows, cell: CGSize(width: 180, height: 50), scale: 4), dir, "figuren")
        let tints = mascotKinds.map { kind in mascotTints.map { tint -> (String, CGImage) in
            ("\(kind.2) \(s(tint.1, tint.2))", one(kind.0, tint.0, 0, 0, 2))
        } }
        write(grid(tints, cell: CGSize(width: 176, height: 50), scale: 2), dir, "farben")
    }

    static func advance(_ engine: Engine, _ t: inout Double, _ secs: Double, idle: Double = 0) -> BrimsyFrame {
        var f = BrimsyFrame()
        let end = t + secs
        while t < end {
            f = engine.frame(now: t, idle: idle)
            t += 1.0 / 60
        }
        return f
    }

    /// Die Notch auf einer gezeichneten Menüleiste, mit Einträgen ab ±135
    /// Punkten um die Mitte. Mit `canvas` (Pixel) in fester Größe, fürs Video.
    static func scene(_ engine: Engine, _ f: BrimsyFrame, scale: CGFloat = 2, canvas: CGSize? = nil) -> CGImage? {
        let bar: CGFloat = 30
        let width = canvas.map { $0.width / scale } ?? max(640, CGFloat(f.w) + 40)
        let height = canvas.map { $0.height / scale } ?? max(bar, CGFloat(f.h)) + 16
        guard let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setFillColor(CGColor(srgbRed: 0.42, green: 0.5, blue: 0.62, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0.93, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: bar))
        ctx.setFillColor(CGColor(gray: 0.35, alpha: 1))
        for i in 0..<6 {
            // Auf der schmalen Fläche des Videos nur ganze Einträge neben der Notch.
            let right = width / 2 + 135 + CGFloat(i) * 30, left = 12 + CGFloat(i) * 26
            if canvas == nil || right + 24 <= width { ctx.fill(CGRect(x: right, y: 9, width: 14, height: 12)) }
            if canvas == nil || left + 30 <= width / 2 - 135 { ctx.fill(CGRect(x: left, y: 12, width: 18, height: 6)) }
        }
        ctx.translateBy(x: (width - CGFloat(f.w)) / 2, y: 0)
        // Das Material selbst gibt es nur im Fenster; hier ein Schleier dafür.
        if f.glass != 0 {
            let area = CGSize(width: CGFloat(f.body_w + 2 * f.shoulder), height: CGFloat(f.body_h))
            ctx.saveGState()
            ctx.translateBy(x: (CGFloat(f.w) - area.width) / 2, y: 0)
            ctx.setFillColor(CGColor(gray: f.light != 0 ? 0.9 : 0.2, alpha: f.glass == 2 ? 0.45 : 0.7))
            ctx.addPath(Backdrop.path(area, radius: f.radius, scale: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }
        engine.draw(0, in: ctx)
        return ctx.makeImage()
    }

    private static func hook(_ engine: Engine, _ helper: String, _ session: String, _ rest: String) {
        engine.command(["cmd": "hook", "helper": helper, "json": #"{"session_id":"\#(session)","cwd":"/w/\#(session)",\#(rest)}"#])
    }

    private static func bars(_ engine: Engine, _ dir: URL, _ t: inout Double) {
        engine.command(["cmd": "set", "settings": ["agents": ["show": "Always", "done_after_s": 0]]])
        write(scene(engine, advance(engine, &t, 1)), dir, "notch-zu")
        engine.command(["cmd": "open", "on": true])
        write(scene(engine, advance(engine, &t, 1.5)), dir, "notch-auf")
        engine.command(["cmd": "open", "on": false])
        _ = advance(engine, &t, 1.5)
        for id in ["claude", "codex", "cursor"] {
            engine.command(["cmd": "agent_mascot", "helper": id, "on": true,
                            "kind": ["claude": "Michi", "codex": "Pixel", "cursor": "Buh"][id]!])
        }
        hook(engine, "claude", "webshop", #""hook_event_name":"PreToolUse","tool_name":"Edit""#)
        hook(engine, "codex", "shop-api", #""hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"cargo build"}"#)
        hook(engine, "cursor", "docs", #""hook_event_name":"postToolUse","tool_name":"Read""#)
        write(scene(engine, advance(engine, &t, 2.3)), dir, "notch-drei-helfer")
        hook(engine, "claude", "webshop", #""hook_event_name":"Notification","notification_type":"permission_prompt""#)
        write(scene(engine, advance(engine, &t, 1)), dir, "notch-meldung")
        engine.command(["cmd": "dismiss"])
        hook(engine, "claude", "webshop", #""hook_event_name":"Stop""#)
        write(scene(engine, advance(engine, &t, 1)), dir, "meldung-fertig")
        engine.command(["cmd": "dismiss"])
        hook(engine, "codex", "shop-api", #""hook_event_name":"SessionEnd""#)
        hook(engine, "cursor", "docs", #""hook_event_name":"sessionEnd""#)
        _ = advance(engine, &t, 8)
    }

    private static func agentsPage(_ engine: Engine, _ dir: URL, _ t: inout Double) {
        // Verbinden, im Testordner: erst dann liest die Seite den Verbrauch.
        engine.command(["cmd": "link", "helper": "claude", "on": true])
        engine.command(["cmd": "link", "helper": "codex", "on": true])
        engine.command(["cmd": "set", "settings": ["claude_limits": true]])
        hook(engine, "claude", "brimsy-mac", #""hook_event_name":"PreToolUse","tool_name":"Edit""#)
        hook(engine, "codex", "shop-api", #""hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm test"}"#)
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        for _ in 0..<3 {
            _ = advance(engine, &t, 3.2)
            Thread.sleep(forTimeInterval: 0.3)
        }
        var f = advance(engine, &t, 0.5)
        write(scene(engine, f), dir, "agenten-liste")
        // Klick auf die Karte von brimsy-mac, der dritten.
        let p = CGPoint(x: CGFloat(f.w) / 2 + 98, y: 76)
        engine.pointer(2, p)
        engine.pointer(3, p)
        _ = advance(engine, &t, 0.1)
        engine.pointer(1)
        f = advance(engine, &t, 1)
        write(scene(engine, f), dir, "agenten-detail-claude")
    }

    /// Ein eigenes Werkzeug, das sagt, wie weit es ist (`--progress`).
    private static func progress(_ home: URL, _ dir: URL) {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("BRIMSY_HOME", home.path, 1)
        let engine = engine(now: 20000)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        var t = 20000.0
        engine.command(["cmd": "add_custom", "name": "Backup"])
        let id = ((engine.state()["custom"] as? [[String: Any]])?.first?["id"] as? String) ?? ""
        engine.command(["cmd": "set", "settings": ["agents": ["show": "Always", "done_after_s": 0], "pages": ["agents": true]]])
        let step = { (event: String, more: [String: Any]) in
            engine.command(["cmd": "step", "helper": id, "event": event, "folder": "/w/photos"]
                .merging(more) { a, _ in a })
        }
        step("working", ["progress": "45", "detail": s("Kopieren", "Copying")])
        write(scene(engine, advance(engine, &t, 2)), dir, "fortschritt-zu")
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        write(scene(engine, advance(engine, &t, 1.5)), dir, "fortschritt-karte")
        engine.command(["cmd": "open", "on": false])
        _ = advance(engine, &t, 1.5)
        step("done", ["detail": s("812 Fotos", "812 photos")])
        write(scene(engine, advance(engine, &t, 1)), dir, "fortschritt-fertig")
        // Zwei Sitzungen: die Karten des Macs, der zweite Text zu lang für eine.
        step("working", ["progress": "60", "detail": s("Kopieren", "Copying")])
        engine.command(["cmd": "step", "helper": id, "event": "working", "session": "music", "folder": "/w/music", "progress": "20",
                        "detail": s("Prüfsummen von 4.812 Dateien vergleichen", "Comparing checksums of 4,812 files")])
        _ = advance(engine, &t, 1.5)
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        write(scene(engine, advance(engine, &t, 2)), dir, "fortschritt-karten-zwei")
    }

    /// Mehrere Sitzungen desselben Helfers, jede mit eigener Figur.
    /// Die Karten je Einstellung von „Namen der Sessions“, mit einer und mit
    /// zwei Sitzungen.
    private static func sessionNames(_ home: URL, _ dir: URL) {
        setenv("BRIMSY_HOME", home.path, 1)
        let engine = engine(now: 12000)
        showExtras(engine)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        var t = 12000.0
        engine.command(["cmd": "link", "helper": "claude", "on": true])
        engine.command(["cmd": "set", "settings": ["pages": ["agents": true]]])
        // Mit laufendem Programm: auch eine allein hat eine Karte.
        let quiet = { (session: String, pid: Int32) in
            for event in ["PreToolUse", "Stop"] {
                engine.command(["cmd": "hook", "helper": "claude", "proc": ["pid": Int(pid)],
                                "json": #"{"session_id":"\#(session)","cwd":"/w/shop-api","hook_event_name":"\#(event)","tool_name":"Edit"}"#])
            }
            engine.command(["cmd": "dismiss"])
        }
        let cards = { (count: String) in
            for (setting, name) in [("Never", "nie"), ("Auto", "auto"), ("Always", "immer")] {
                engine.command(["cmd": "set", "settings": ["agent_sessions": ["names": setting]]])
                engine.command(["cmd": "open", "on": true])
                engine.command(["cmd": "page", "page": "agents"])
                write(scene(engine, advance(engine, &t, 2)), dir, "namen-\(count)-\(name)")
                engine.command(["cmd": "open"])
                _ = advance(engine, &t, 1)
            }
        }
        quiet("eins", getpid())
        cards("eine")
        quiet("zwei", getppid())
        cards("zwei")
    }

    private static func sessions(_ home: URL, _ dir: URL) {
        let projects = home.appendingPathComponent("claude/projects/p")
        try? FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        let names = ["brimsy-mac", "shop-api", "docs", "website", "infra"]
        // Frische Limits des Kontos, damit nichts nachgefragt wird.
        let now = Date(), iso = ISO8601DateFormatter()
        let limits = #"{"cachedUsageUtilization":{"fetchedAtMs":\#(Int(now.timeIntervalSince1970 * 1000)),"utilization":{"five_hour":{"utilization":47,"resets_at":"\#(iso.string(from: now.addingTimeInterval(9000)))"},"seven_day":{"utilization":78,"resets_at":"\#(iso.string(from: now.addingTimeInterval(250000)))"}}}}"#
        try? limits.write(to: home.appendingPathComponent("claude/.claude.json"), atomically: true, encoding: .utf8)
        for (i, name) in names.enumerated() {
            let used = 30000 + i * 34000, out = 8200 + i * 33000
            let line = #"{"type":"assistant","cwd":"/w/\#(name)","timestamp":"\#(iso.string(from: now.addingTimeInterval(-60)))","message":{"id":"m\#(i)","model":"claude-opus-5-6","usage":{"input_tokens":2000,"cache_creation_input_tokens":0,"cache_read_input_tokens":\#(used),"output_tokens":\#(out)}}}"#
            try? (line + "\n").write(to: projects.appendingPathComponent(name + ".jsonl"), atomically: true, encoding: .utf8)
        }
        let engine = engine(now: 9000)
        showExtras(engine)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        var t = 9000.0
        engine.command(["cmd": "link", "helper": "claude", "on": true])
        engine.command(["cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi", "tint": "Own"])
        engine.command(["cmd": "set", "settings": ["agents": ["done_after_s": 0], "pages": ["agents": true], "claude_limits": true]])
        let step = { (name: String, tool: String) in
            hook(engine, "claude", name, #""hook_event_name":"PreToolUse","tool_name":"\#(tool)""#)
        }
        let shot = { (name: String) in write(scene(engine, advance(engine, &t, 1.5)), dir, name) }
        let page = { (name: String) in
            engine.command(["cmd": "open", "on": true])
            engine.command(["cmd": "page", "page": "agents"])
            for _ in 0..<3 {
                _ = advance(engine, &t, 3.2)
                Thread.sleep(forTimeInterval: 0.3)
            }
            shot(name)
            engine.command(["cmd": "open"])
            _ = advance(engine, &t, 1)
        }
        step(names[0], "Edit")
        step(names[1], "Bash")
        page("sitzungen-seite-zwei")
        let title = #"{"type":"custom-title","customTitle":"Fix the login page","sessionId":"x"}"#
        try? (title + "\n").write(to: projects.appendingPathComponent("login.jsonl"), atomically: true, encoding: .utf8)
        let twin = { (event: String) in
            engine.command(["cmd": "hook", "helper": "claude",
                            "json": #"{"session_id":"login","cwd":"/w/\#(names[1])",\#(event)}"#])
        }
        twin(#""hook_event_name":"PreToolUse","tool_name":"Edit""#)
        page("sitzungen-namen-gleicher-ordner")
        twin(#""hook_event_name":"Notification","notification_type":"permission_prompt""#)
        shot("sitzungen-meldung-name")
        engine.command(["cmd": "dismiss"])
        twin(#""hook_event_name":"SessionEnd""#)
        _ = advance(engine, &t, 8)
        // Klick auf eine Karte: die Seite dieser Sitzung.
        for (name, side) in [("sitzungen-detail", -49.0), ("sitzungen-detail-zweite", 49.0)] {
            engine.command(["cmd": "open", "on": true])
            engine.command(["cmd": "page", "page": "agents"])
            let f = advance(engine, &t, 1.5)
            let card = CGPoint(x: CGFloat(f.w) / 2 + side, y: 76)
            engine.pointer(2, card)
            engine.pointer(3, card)
            for _ in 0..<3 {
                _ = advance(engine, &t, 3.2)
                Thread.sleep(forTimeInterval: 0.3)
            }
            shot(name)
            // Zurück zur Übersicht.
            let back = CGPoint(x: (CGFloat(f.w) - CGFloat(f.body_w)) / 2 + 28, y: 18)
            engine.pointer(2, back)
            engine.pointer(3, back)
            if side < 0 { shot("sitzungen-zurueck") }
            engine.command(["cmd": "open"])
            _ = advance(engine, &t, 1)
        }
        step(names[2], "Read")
        shot("sitzungen-notch-drei")
        // Eine fertige, deren Programm noch läuft: sie schläft hinten.
        engine.command(["cmd": "hook", "helper": "claude", "proc": ["pid": Int(getpid())],
                        "json": #"{"session_id":"\#(names[2])","cwd":"/w/\#(names[2])","hook_event_name":"Stop"}"#])
        _ = advance(engine, &t, 1)
        engine.command(["cmd": "dismiss"])
        shot("sitzungen-notch-ruht")
        step(names[3], "Edit")
        shot("sitzungen-notch-vier-266")
        engine.setMaxWidth(250)
        shot("sitzungen-notch-vier-250")
        engine.setMaxWidth(266)
        step(names[4], "Bash")
        shot("sitzungen-notch-fuenf")
        page("sitzungen-seite-fuenf")
        for name in ["mobile", "tools", "scripts"] { step(name, "Read") }
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        var f = advance(engine, &t, 1.5)
        write(scene(engine, f), dir, "sitzungen-seite-acht")
        // Weiter zur fünften bis achten Karte.
        let next = CGPoint(x: (CGFloat(f.w) + CGFloat(f.body_w)) / 2 - 42, y: 76)
        engine.pointer(2, next)
        engine.pointer(3, next)
        f = advance(engine, &t, 1.5)
        write(scene(engine, f), dir, "sitzungen-seite-acht-weiter")
        engine.command(["cmd": "open"])
        _ = advance(engine, &t, 1)
        hook(engine, "claude", names[1], #""hook_event_name":"Stop""#)
        shot("sitzungen-meldung-zweite")
    }

    /// Das Einstellungsfenster, ohne es je zu zeigen. Die Laufschleife läuft
    /// dabei nicht, also erscheint auch keine Leiste.
    private static func settings(_ engine: Engine, _ dir: URL) {
        _ = NSApplication.shared
        let model = SettingsModel(bar: BarController(engine: engine))
        let ids = SettingsView(model: model, selected: "general").parts.map(\.id)
        for id in ids {
            window(SettingsView(model: model, selected: id, flat: true), .darkAqua, dir, "einstellungen-" + id)
        }
        // Die Liste der Seiten und Unterseiten auch hell (Geräte: ab Werk aus).
        for id in ["pages", "water", "devices"] {
            window(SettingsView(model: model, selected: id, flat: true), .aqua, dir, "einstellungen-" + id + "-hell")
        }
        // "Was ist neu" hell und dunkel, die anderen Listen und ein Sprung.
        window(SettingsView(model: model, selected: "news", flat: true), .aqua, dir, "einstellungen-news-hell")
        window(SettingsView(model: model, selected: "news", flat: true, newsTab: 1), .darkAqua, dir, "einstellungen-news-geaendert")
        window(SettingsView(model: model, selected: "news", flat: true, newsTab: 2), .darkAqua, dir, "einstellungen-news-behoben")
        window(SettingsView(model: model, selected: "notices", flat: true, lit: model.t("Nicht stören", "Do not disturb")),
               .darkAqua, dir, "einstellungen-markiert")
        // "Charakter" aufgeklappt, mit einer eigenen Wahl.
        model.showsAntics = true
        model.send(["cmd": "antic", "key": "music", "on": true])
        window(SettingsView(model: model, selected: "mascot", flat: true), .darkAqua, dir, "einstellungen-figur-charakter")
        model.send(["cmd": "mood", "mood": "Quiet"])
        model.showsAntics = false
        // Die Looks: je Art mit den Reglern, dazu eine eigene Mischung.
        model.advanced = true
        for (style, name) in [("Classic", "klassisch"), ("Frost", "milchglas")] {
            model.send(["cmd": "set", "settings": ["style": style]])
            window(SettingsView(model: model, selected: "look", flat: true), .darkAqua, dir, "einstellungen-look-" + name)
        }
        model.send(["cmd": "set", "settings": ["classic_look": ["opacity": 0.7], "style": "Classic"]])
        window(SettingsView(model: model, selected: "look", flat: true), .darkAqua, dir, "einstellungen-look-eigen")
        model.advanced = false
        model.send(["cmd": "set", "settings": ["classic_look": ["opacity": 1]]])
        // README: die Verbindungen mit eingeschalteten Rex-Terminals.
        engine.command(["cmd": "rex", "on": true])
        let linked = SettingsModel(bar: BarController(engine: engine))
        window(SettingsView(model: linked, selected: "ai", flat: true), .darkAqua, dir, "einstellungen-ai")
        window(SettingsView(model: linked, selected: "mascot", mascotFor: "claude", flat: true), .darkAqua, dir, "einstellungen-figur-helfer")
        window(SettingsView(model: linked, selected: "general", query: linked.t("Namen der Sessions", "Session names"), flat: true),
               .darkAqua, dir, "einstellungen-suche-sessions")
        window(SettingsView(model: model, selected: "look", flat: true), .aqua, dir, "einstellungen-look-hell")
        window(SettingsView(model: model, selected: "general", query: ["de": "Ton", "es": "son", "nl": "geluid", "fr": "son", "zh": "声音"][language] ?? "sound", flat: true), .darkAqua, dir, "einstellungen-suche")
    }

    /// Die Zeilen unter „Über“ zu einer neuen Version und die beiden Meldungen
    /// in der Notch (Geschenk, Partyhut).
    private static func updates(_ home: URL, _ dir: URL) {
        setenv("BRIMSY_HOME", home.path, 1)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // Die Kopie lief schon einmal mit einer älteren Version (keine neue Installation).
        try? "{}".write(to: home.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        try? #"{"ran":"0.1.0","checked_at":0,"told":""}"#
            .write(to: home.appendingPathComponent("update.json"), atomically: true, encoding: .utf8)
        let engine = engine(now: 1000)
        engine.setMaxWidth(266)
        // Sonst stünde die Trinkerinnerung im Weg.
        engine.command(["cmd": "set", "settings": ["mascot": true, "pages": ["water": false]]])
        engine.command(["cmd": "update_setup", "version": "0.3.0", "possible": true])
        var t = 1000.0
        write(scene(engine, advance(engine, &t, 6)), dir, "meldung-partyhut")
        engine.command(["cmd": "dismiss"])
        _ = advance(engine, &t, 2)
        engine.command(["cmd": "update_status", "status": "newer", "version": "0.3.1"])
        write(scene(engine, advance(engine, &t, 1.5)), dir, "meldung-geschenk")
        engine.command(["cmd": "dismiss"])
        let about = { (name: String, replaceable: Bool) in
            let model = SettingsModel(bar: BarController(engine: engine))
            model.replaceable = { replaceable }
            window(SettingsView(model: model, selected: "about", flat: true), .darkAqua, dir, "einstellungen-update-" + name)
        }
        about("neu", true)
        engine.command(["cmd": "update_step", "step": "getting", "percent": 42])
        about("laden", true)
        engine.command(["cmd": "update_step", "step": "failed"])
        about("fehlgeschlagen", true)
        engine.command(["cmd": "update_step", "step": "idle"])
        about("ohne-schreibrecht", false)
    }

    private static func window(_ root: SettingsView, _ appearance: NSAppearance.Name, _ dir: URL, _ name: String) {
        let view = NSHostingView(rootView: root)
        view.appearance = NSAppearance(named: appearance)
        let size = view.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = view.appearance
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        write(rep.cgImage, dir, name)
    }
}
