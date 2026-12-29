import AppKit

/// Karten, offenes Terminal mit Beispielinhalt und Kopfzeile. Ohne Rex: die
/// Brücke bekommt erfundene Blöcke, das Terminal erfundenen Text.
extension Shots {
    static func rex(_ home: URL, _ dir: URL) {
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("claude/projects/p"), withIntermediateDirectories: true)
        let now = Date(), iso = ISO8601DateFormatter()
        let limits = #"{"cachedUsageUtilization":{"fetchedAtMs":\#(Int(now.timeIntervalSince1970 * 1000)),"utilization":{"five_hour":{"utilization":47,"resets_at":"\#(iso.string(from: now.addingTimeInterval(9000)))"},"seven_day":{"utilization":78,"resets_at":"\#(iso.string(from: now.addingTimeInterval(250000)))"}}}}"#
        try? limits.write(to: home.appendingPathComponent("claude/.claude.json"), atomically: true, encoding: .utf8)
        let names = ["brimsy-mac", "shop-api", "docs"]
        for (i, name) in names.enumerated() {
            let line = #"{"type":"assistant","cwd":"/w/\#(name)","timestamp":"\#(iso.string(from: now.addingTimeInterval(-60)))","message":{"id":"m\#(i)","model":"claude-opus-5-6","usage":{"input_tokens":2000,"cache_creation_input_tokens":0,"cache_read_input_tokens":\#(30000 + i * 45000),"output_tokens":900}}}"#
            try? (line + "\n").write(to: home.appendingPathComponent("claude/projects/p/\(name).jsonl"), atomically: true, encoding: .utf8)
        }
        let engine = engine(now: 20000)
        showExtras(engine)
        engine.setScreen(1512, 900, 2)
        engine.setMaxWidth(266)
        var t = 20000.0
        engine.command(["cmd": "link", "helper": "claude", "on": true])
        engine.command(["cmd": "rex", "on": true])
        engine.command(["cmd": "set", "settings": ["claude_limits": true, "agents": ["done_after_s": 0]]])
        for (i, name) in names.enumerated() {
            engine.command(["cmd": "hook", "helper": "claude",
                            "json": #"{"session_id":"\#(name)","cwd":"/w/\#(name)","hook_event_name":"PreToolUse","tool_name":"\#(["Edit", "Bash", "Read"][i])"}"#,
                            "rex": ["block": "block:0\(i)", "server": "unix:///tmp/nirgends.sock", "pids": [Int(getpid())]]])
        }
        write(scene(engine, advance(engine, &t, 2.3)), dir, "rex-zu")
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        for _ in 0..<3 {
            _ = advance(engine, &t, 3.2)
            Thread.sleep(forTimeInterval: 0.3)
        }
        var f = advance(engine, &t, 0.5)
        write(scene(engine, f), dir, "rex-karten")
        let card = CGPoint(x: CGFloat(f.w) / 2 - 98, y: 76)
        engine.pointer(2, card)
        engine.pointer(3, card)
        _ = advance(engine, &t, 0.2)
        _ = engine.requests()

        let area = NotchLayout.terminalArea(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                            visible: CGRect(x: 0, y: 0, width: 1512, height: 952), bar: 30, notch: 0, scale: 1)
        engine.command(["cmd": "terminal_size", "w": area.width + 20, "h": area.height + 52])
        f = advance(engine, &t, 2)
        // Ein helles Thema, wie Rex es dem Block gibt.
        let ansi: [UInt32] = [0x4D3F33, 0xC8432F, 0x5C8A3C, 0xAC7C14, 0x3F74A8, 0xA2538C, 0x38857A, 0xECDFC2,
                              0x8A7A68, 0xE0553F, 0x6FA24A, 0xC79320, 0x5089BF, 0xB968A2, 0x479E91, 0xFFFCF2]
        let cream = RexTheme(foreground: 0x4D3F33, background: 0xFBF3DD, cursor: 0xD1603D,
                             palette: Dictionary(uniqueKeysWithValues: ansi.enumerated().map { ($0, $1) }), dark: false)
        let looks: [(String, NSAppearance.Name, RexTheme?)] = [
            ("rex-terminal", .darkAqua, nil), ("rex-terminal-hell", .aqua, cream)]
        for (name, appearance, theme) in looks {
            let pane = TerminalPane()
            pane.appearance = NSAppearance(named: appearance)
            pane.area = area
            pane.setFont(13)
            let grid = pane.grid
            pane.fit(cols: grid.cols, rows: grid.rows)
            pane.theme = theme
            pane.seat(NSRect(x: TerminalPane.edge, y: 0, width: CGFloat(f.term_w), height: CGFloat(f.term_h)))
            let window = NSWindow(contentRect: pane.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = pane
            pane.layout()
            pane.show(Data(sample(cols: grid.cols, rows: grid.rows, dark: pane.colors.dark).utf8))
            pane.term.display()
            pane.term.display()
            defer { window.close() }
            guard let rep = pane.bitmapImageRepForCachingDisplay(in: pane.bounds) else { return }
            pane.cacheDisplay(in: pane.bounds, to: rep)
            guard let back = scene(engine, f), let shot = rep.cgImage,
                  let ctx = CGContext(data: nil, width: back.width, height: back.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(back, in: CGRect(x: 0, y: 0, width: back.width, height: back.height))
            let left = (CGFloat(back.width) / 2 - CGFloat(f.w)) / 2 + CGFloat(f.term_x)
            let top = CGFloat(f.term_y) + CGFloat(f.term_h)
            let at = CGRect(x: (left - TerminalPane.edge) * 2, y: CGFloat(back.height) - top * 2,
                            width: pane.frame.width * 2, height: CGFloat(f.term_h) * 2)
            // Die runden Ecken wie auf dem Bildschirm.
            ctx.addPath(CGPath(roundedRect: at, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.clip()
            // Den Grund zeichnen auf dem Bildschirm die Layer; im Abzug fehlt er.
            ctx.setFillColor(pane.term.nativeBackgroundColor.cgColor)
            ctx.fill(at)
            ctx.draw(shot, in: at)
            let whole = ctx.makeImage()
            write(whole, dir, name)
            if name == "rex-terminal" {
                let head = CGRect(x: ((CGFloat(back.width) / 2 - CGFloat(f.body_w)) / 2) * 2, y: 0, width: CGFloat(f.body_w) * 2, height: 46 * 2)
                write(whole?.cropping(to: head), dir, "rex-kopfzeile")
            }
        }
    }

    /// Wie Claude Code nach dem Umbruch auf die Breite der Notch; alles erfunden.
    private static func sample(cols: Int, rows: Int, dark: Bool) -> String {
        // Wie die Themen von Claude Code: Unterschiede dunkel oder hell unterlegt.
        let (gone, come) = dark ? (52, 22) : (224, 194)
        let dim = "\u{1b}[38;5;244m", off = "\u{1b}[0m", bold = "\u{1b}[1m", dot = "\u{1b}[32m⏺\u{1b}[0m"
        let wrap = { (text: String, indent: String) -> [String] in
            var lines: [String] = [], line = ""
            for word in text.split(separator: " ") {
                if !line.isEmpty, line.count + word.count + 1 > cols - indent.count - 1 {
                    lines.append(indent + line)
                    line = ""
                }
                line += (line.isEmpty ? "" : " ") + word
            }
            return lines + [indent + line]
        }
        var history = [
            "\u{1b}[1;38;5;208m✻\(off) \(bold)Claude Code\(off)  ~/Developer/brimsy-mac", "",
            "\(dim)>\(off) " + s("Prüfe, warum der Warenkorb bei Umlauten im Gutscheincode leer bleibt.",
                                      "Find out why the cart stays empty when a coupon code has accents."), "",
        ]
        history += wrap(s("Ich sehe mir zuerst an, wie der Code gelesen und verglichen wird. Danach schreibe ich eine Prüfung, die den Fehler nachstellt, und ändere erst dann die Stelle selbst.",
                          "I will first look at how the code is read and compared. Then I write a test that reproduces the problem, and only after that change the line itself."), "  ")
        history += ["", "\(dot) \(bold)Read\(off)(src/cart/coupon.ts)", "  ⎿  Read 118 lines", "",
                    "\(dot) \(bold)Update\(off)(src/cart/coupon.ts)",
                    "  ⎿  \u{1b}[48;5;\(gone)m - return codes.find(c => c === input)\u{1b}[K\(off)",
                    "     \u{1b}[48;5;\(come)m + return codes.find(c => c === input.normalize('NFC'))\u{1b}[K\(off)", "",
                    "\(dot) \(bold)Bash\(off)(npm test -- coupon)", "  ⎿  \u{1b}[32mTests: 24 passed, 24 total\(off)", ""]
        history += wrap(s("Die Ursache war die Schreibweise der Umlaute: Vom Handy kommt das ü als zwei Zeichen an, in der Liste steht es als eines. Beide werden jetzt vor dem Vergleich vereinheitlicht. Soll ich den Stand festschreiben?",
                          "The cause was how accented letters are encoded: a phone sends é as two characters, the list stores it as one. Both are now normalised before comparing. Shall I commit this?"), "")
        history.append("")
        let rule = String(repeating: "─", count: cols - 2)
        let foot = ["\(dim)╭\(rule)╮\(off)",
                    "\(dim)│\(off) > \u{1b}[7m \(off)" + String(repeating: " ", count: cols - 6) + "\(dim)│\(off)",
                    "\(dim)╰\(rule)╯\(off)",
                    "  \(dim)opus · brimsy-mac · main · \(s("Kontext 38 %", "context 38%"))\(off)",
                    "  \u{1b}[38;5;208m⏵⏵ accept edits on\(off) \(dim)(shift+tab to cycle)\(off)"]
        let room = rows - foot.count
        let shown = history.count > room ? Array(history.suffix(room)) : history + Array(repeating: "", count: room - history.count)
        return (shown + foot).joined(separator: "\r\n")
    }
}
