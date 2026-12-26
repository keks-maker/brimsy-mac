import AppKit
import SwiftUI

/// `Brimsy --shots <Ordner>`: rendert die Flächen zu PNGs, ohne Fenster und
/// ohne die Daten des Nutzers (eigener Ordner für alles).
enum Shots {
    static func run(into dir: URL) {
        MacServices.offline = true
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let sand = fm.temporaryDirectory.appendingPathComponent("brimsy-shots-\(getpid())")
        defer { try? fm.removeItem(at: sand) }
        sandbox(sand)
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 1000)
        engine.setMaxWidth(266)
        figures(engine, dir)
        var t = 1000.0
        bars(engine, dir, &t)
        agentsPage(engine, dir, &t)
        pages(sand.appendingPathComponent("seiten"), dir)
        settings(engine, dir)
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
        try? (claude + "\n").write(to: sand.appendingPathComponent("claude/projects/p/a.jsonl"), atomically: true, encoding: .utf8)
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
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: dir.appendingPathComponent(name + ".png"))
        print(name)
    }

    /// Mehrere Bilder als Raster auf grauem Grund.
    private static func grid(_ rows: [[(String, CGImage)]], cell: CGSize, scale: CGFloat) -> CGImage? {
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
        let states: [(String, UInt32, Double)] = [("ruhe", 0, 0), ("arbeitet", 1, 1.3), ("schlaeft", 2, 0)]
        func one(_ kind: String, _ tint: String, _ state: UInt32, _ t: Double, _ scale: CGFloat) -> CGImage {
            engine.preview(kind: kind, tint: tint, state: state, t: t)
            return Renderer.image(engine.drawList(1), size: CGSize(width: 170, height: 34), scale: scale)!
        }
        let rows = mascotKinds.map { kind in states.map { (name, state, t) -> (String, CGImage) in
            ("\(kind.1) \(name)", one(kind.0, "Own", state, t, 4))
        } }
        write(grid(rows, cell: CGSize(width: 180, height: 50), scale: 4), dir, "figuren")
        let tints = mascotKinds.map { kind in mascotTints.map { tint -> (String, CGImage) in
            ("\(kind.1) \(tint.1)", one(kind.0, tint.0, 0, 0, 2))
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
    /// Punkten um die Mitte wie beim Nutzer.
    static func scene(_ engine: Engine, _ f: BrimsyFrame) -> CGImage? {
        let scale: CGFloat = 2, bar: CGFloat = 30
        let width = max(640, CGFloat(f.w) + 40)
        let height = max(bar, CGFloat(f.h)) + 16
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
            ctx.fill(CGRect(x: width / 2 + 135 + CGFloat(i) * 30, y: 9, width: 14, height: 12))
            ctx.fill(CGRect(x: 12 + CGFloat(i) * 26, y: 12, width: 18, height: 6))
        }
        ctx.translateBy(x: (width - CGFloat(f.w)) / 2, y: 0)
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
        for _ in 0..<3 {
            _ = advance(engine, &t, 3.2)
            Thread.sleep(forTimeInterval: 0.3)
        }
        var f = advance(engine, &t, 0.5)
        write(scene(engine, f), dir, "agenten-liste")
        // Klick auf die erste Kachel (die Fläche ist so breit wie `panel_w`).
        let p = CGPoint(x: CGFloat(f.w) / 2 - 70, y: 80)
        engine.pointer(2, p)
        engine.pointer(3, p)
        _ = advance(engine, &t, 0.1)
        engine.pointer(1)
        f = advance(engine, &t, 1)
        write(scene(engine, f), dir, "agenten-detail-claude")
    }

    /// Das Einstellungsfenster, ohne es je zu zeigen. Die Laufschleife läuft
    /// dabei nicht, also erscheint auch keine Leiste.
    private static func settings(_ engine: Engine, _ dir: URL) {
        _ = NSApplication.shared
        let model = SettingsModel(bar: BarController(engine: engine))
        for (tab, name) in [(0, "figur"), (1, "lage"), (2, "helfer"), (3, "agenten"), (4, "seiten"), (5, "hinweise")] {
            let view = NSHostingView(rootView: SettingsView(model: model, tab: tab))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            write(rep.cgImage, dir, "einstellungen-" + name)
        }
    }
}
