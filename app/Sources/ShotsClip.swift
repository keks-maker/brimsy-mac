import AppKit

/// `Brimsy --clip <Ordner>`: die Sitzungen als Bildfolge (30 je Sekunde) aus
/// der Engine mit vorgegebener Zeit, ohne Fenster und mit Beispieldaten in
/// einem eigenen Ordner. Zusammengesetzt mit
/// `ffmpeg -framerate 30 -i <Ordner>/%04d.png -c:v libx264 -pix_fmt yuv420p clip.mp4`.
extension Shots {
    static func clip(into dir: URL) {
        MacServices.offline = true
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let home = fm.temporaryDirectory.appendingPathComponent("brimsy-clip-\(getpid())")
        defer { try? fm.removeItem(at: home) }
        clipSandbox(home)

        let engine = engine(now: 1000)
        showExtras(engine)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        engine.command(["cmd": "link", "helper": "claude", "on": true])
        engine.command(["cmd": "link", "helper": "codex", "on": true])
        // Ohne Trink-Erinnerung, zu jeder Uhrzeit.
        engine.command(["cmd": "set", "settings": ["agents": ["show": "Always", "done_after_s": 0],
                                                   "pages": ["agents": true, "water": false]]])
        engine.command(["cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi", "tint": "Orange"])
        engine.command(["cmd": "agent_mascot", "helper": "codex", "on": true, "kind": "Kero", "tint": "Blue"])

        let step = { (helper: String, session: String, folder: String, event: String, tool: String) in
            var command: [String: Any] = ["cmd": "hook", "helper": helper,
                "json": #"{"session_id":"\#(session)","cwd":"/w/\#(folder)","hook_event_name":"\#(event)","tool_name":"\#(tool)"}"#]
            // Die fertige schläft nur, solange ihr Programm läuft.
            if session == "docs" { command["proc"] = ["pid": Int(getpid())] }
            engine.command(command)
        }
        let claude = { (session: String, folder: String, tool: String) in
            step("claude", session, folder, "PreToolUse", tool)
        }
        var f = BrimsyFrame()
        var events: [(Double, () -> Void)] = [
            (0.8, { claude("login", "shop-api", "Edit") }),
            (3.4, { claude("docs", "docs", "Bash") }),
            (5.0, { claude("coupons", "shop-api", "Read") }),
            (6.8, { step("codex", "site", "website", "PreToolUse", "Bash") }),
            (9.0, { step("claude", "docs", "docs", "Stop", "Bash") }),
            (15.5, { claude("login", "shop-api", "Bash") }),
            (17.0, { claude("coupons", "shop-api", "Edit") }),
            (19.5, {
                engine.command(["cmd": "open", "on": true])
                engine.command(["cmd": "page", "page": "agents"])
            }),
            // Weiter zur vierten Karte (Codex).
            (23.0, {
                let next = CGPoint(x: (CGFloat(f.w) + CGFloat(f.body_w)) / 2 - 42, y: 76)
                engine.pointer(2, next)
                engine.pointer(3, next)
                engine.pointer(1)
            }),
            (26.2, { engine.command(["cmd": "open", "on": false]) }),
        ]
        let captions: [(Double, String)] = [
            (0, "One figure per session, in the helper's colour"),
            (9.0, "A session's notice shows its figure and name"),
            (15.1, "Mac extra, off by default: finished sessions stay asleep"),
            (19.5, "Agents page: a card for each session"),
            (26.4, ""),
        ]

        let size = CGSize(width: 1280, height: 720)
        let length = 28.0
        // Zwei Schritte der Engine je Bild, wie am Bildschirm mit 60 Hz.
        for tick in 0..<Int(length * 60) {
            let at = Double(tick) / 60
            while let next = events.first, next.0 <= at {
                next.1()
                events.removeFirst()
            }
            // Verbrauch und Titel liest die Brücke nebenher.
            if tick % 6 == 0, at >= 19.5, at < 21 { Thread.sleep(forTimeInterval: 0.05) }
            f = engine.frame(now: 1000 + at, idle: 0)
            guard tick % 2 == 0, let back = scene(engine, f, scale: 2.5, canvas: size) else { continue }
            let text = captions.last { $0.0 <= at }?.1 ?? ""
            autoreleasepool {
                write(captioned(back, text), dir, String(format: "%04d", tick / 2))
            }
        }
    }

    private static func clipSandbox(_ home: URL) {
        let fm = FileManager.default
        for sub in ["claude/projects/p", "codex/sessions"] {
            try? fm.createDirectory(at: home.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        setenv("CODEX_HOME", home.appendingPathComponent("codex").path, 1)
        setenv("BRIMSY_PASTEBOARD", "de.keks.brimsy.shots", 1)
        let at = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60))
        // Zwei Sitzungen im selben Ordner: ihre Titel unterscheiden sie.
        for (session, folder, title, used) in [("login", "shop-api", "Fix the login", 64000), ("coupons", "shop-api", "Add coupons", 118000),
                                               ("docs", "docs", "", 31000)] {
            var lines = [#"{"type":"assistant","cwd":"/w/\#(folder)","timestamp":"\#(at)","message":{"id":"\#(session)","model":"claude-opus-5-6","usage":{"input_tokens":2000,"cache_creation_input_tokens":0,"cache_read_input_tokens":\#(used),"output_tokens":900}}}"#]
            if !title.isEmpty { lines.append(#"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(session)"}"#) }
            try? (lines.joined(separator: "\n") + "\n").write(to: home.appendingPathComponent("claude/projects/p/\(session).jsonl"),
                                                            atomically: true, encoding: .utf8)
        }
    }

    /// Die Bildunterschrift unten in der Mitte.
    private static func captioned(_ back: CGImage, _ text: String) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: back.width, height: back.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(back, in: CGRect(x: 0, y: 0, width: back.width, height: back.height))
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34, weight: .medium), .foregroundColor: NSColor.white]
        let width = (text as NSString).size(withAttributes: attributes).width
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: CGPoint(x: (CGFloat(back.width) - width) / 2, y: 56), withAttributes: attributes)
        NSGraphicsContext.current = nil
        return ctx.makeImage()
    }
}
