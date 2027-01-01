import AppKit

/// „Fast voll“, der Weg zum Fenster einer Session und wer bei mehreren vorangeht.
extension Selftest {
    /// Ein Schritt wie von `Brimsy --helper`, mit der Kette zu seinem Fenster.
    private static func step(_ s: Stage, _ session: String, _ fields: String, helper: String = "claude", pid: Int = 4711) {
        s.engine.command(["cmd": "hook", "helper": helper, "chain": [["pid": pid, "start": 5]],
                          "json": #"{"session_id":"\#(session)","cwd":"/w/\#(session)",\#(fields)}"#])
    }

    private static let edit = #""hook_event_name":"PreToolUse","tool_name":"Edit""#
    private static let stop = #""hook_event_name":"Stop""#

    /// Die Antwort der Session mit 90 % Kontext, mit der Uhr der Prüfung.
    private static func answer(_ s: Stage, _ session: String) {
        let dir = s.home.appendingPathComponent("claude/projects/p")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let at = ISO8601DateFormatter().string(from: s.noon)
        let line = #"{"type":"assistant","timestamp":"\#(at)","message":{"id":"m","model":"claude-opus-5-6","usage":{"input_tokens":0,"cache_read_input_tokens":360000,"output_tokens":9}}}"#
        written("Protokoll", (try? (line + "\n").write(to: dir.appendingPathComponent("\(session).jsonl"), atomically: true, encoding: .utf8)) != nil)
        step(s, session, stop)
        // Der Faden liest; die Meldung kommt mit dem nächsten Bild.
        Thread.sleep(forTimeInterval: 0.3)
    }

    static func nearlyFull() {
        for on in [true, false] {
            let s = Stage()
            s.engine.command(["cmd": "link", "helper": "claude", "on": true])
            s.engine.command(["cmd": "set", "settings": ["agents": ["full": on]]])
            s.settle()
            step(s, "shop-api", edit)
            s.run(2)
            answer(s, "shop-api")
            s.run(0.8)
            let peek = s.now("peek")
            s.snap(on ? "Meldung fast voll" : "Schalter aus")
            check(on ? "90 % Kontext" : "90 % bei ausgeschaltetem Schalter", on ? "Meldung „fast voll“" : "keine Meldung",
                  peek.isEmpty ? "keine" : peek, peek.contains("Full(Context(90))") == on)
            guard on else { continue }
            s.run(14)
            answer(s, "shop-api")
            s.run(0.8)
            check("dieselbe Session nochmal", "keine zweite Meldung", s.now("peek").isEmpty ? "keine" : s.now("peek"),
                  !s.now("peek").contains("Full"))
        }
    }

    static func doors() {
        var asked: [[String: Any]] = []
        MacServices.windowProbe = { asked.append($0) }
        defer { (MacServices.windowProbe, MacServices.reachProbe) = (nil, nil) }
        let pid = { (r: [String: Any]?) in ((r?["chain"] as? [[String: Any]])?.first?["pid"] as? NSNumber)?.intValue ?? 0 }
        for reachable in [false, true] {
            asked = []
            MacServices.reachProbe = { _ in reachable }
            let s = Stage()
            s.engine.command(["cmd": "set", "settings": ["agents": ["show": "Always"], "pages": ["agents": true]]])
            s.settle()
            step(s, "shop-api", edit)
            s.run(2)
            s.snap(reachable ? "Figur mit Ziel" : "Figur ohne Ziel")
            s.click(CGFloat(s.frame.w) / 2, 15)
            s.run(1)
            if reachable {
                check("Klick auf die arbeitende Figur", "Auftrag für ihr Fenster, Notch bleibt zu",
                      "PID \(pid(asked.last)), offen \(s.flag("expanded"))", pid(asked.last) == 4711 && !s.flag("expanded"))
            } else {
                check("Klick ohne bekanntes Ziel", "kein Auftrag, wie bisher", "\(asked.count) Aufträge", asked.isEmpty)
            }
        }
        var pictures: [Data] = []
        for reachable in [false, true] {
            MacServices.reachProbe = { _ in reachable }
            let s = Stage()
            s.engine.command(["cmd": "set", "settings": ["pages": ["agents": true]]])
            s.settle()
            step(s, "shop-api", edit)
            step(s, "web", edit, pid: 4712)
            s.engine.command(["cmd": "agents_page"])
            s.run(1.5)
            pictures.append(s.snap(reachable ? "Karten mit Knopf" : "Karten ohne Ziel"))
        }
        check("zwei Karten mit Ziel", "Knopf auf den Karten", pictures[0] == pictures[1] ? "gleiches Bild" : "Bild anders",
              pictures[0] != pictures[1])
    }

    static func helperBesideSong() {
        var asked: [[String: Any]] = []
        MacServices.windowProbe = { asked.append($0) }
        MacServices.reachProbe = { _ in true }
        defer { (MacServices.windowProbe, MacServices.reachProbe) = (nil, nil) }
        let s = Stage(mood: nil)
        s.engine.command(["cmd": "set", "settings": ["agents": ["show": "Always"]]])
        s.settle()
        s.engine.command(["cmd": "media", "session": ["app_id": "a", "app_name": "A", "title": "Canción", "artist": "Artista",
                                                      "duration": 200, "position": 10, "playing": true]])
        s.run(1)
        let alone = s.snap("Nur der Song")
        step(s, "shop-api", edit)
        s.run(2)
        let both = s.snap("Song und Helfer")
        check("ein Helfer beim Song", "beide in der geschlossenen Notch",
              "offen \(s.flag("expanded")), Bild \(alone == both ? "gleich" : "anders")", !s.flag("expanded") && alone != both)
        // Die Figur steht rechts von der Mitte; wo, sagt die Brücke.
        s.click(CGFloat(s.frame.w) / 2 + CGFloat(s.number("helper_x")), 15)
        s.run(1)
        check("Klick auf den Helfer beim Song", "Auftrag für sein Fenster, Notch bleibt zu",
              "\(asked.count) Aufträge, offen \(s.flag("expanded"))", !asked.isEmpty && !s.flag("expanded"))
    }

    static func several() {
        var pictures: [String: Data] = [:]
        for (label, choice) in [("Einer je Helfer", "Together" as Any), ("Codex zuerst", ["First": "Codex"] as Any)] {
            let s = Stage()
            s.engine.command(["cmd": "set", "settings": ["agents": ["show": "Always"]]])
            s.engine.command(["cmd": "several", "value": choice])
            s.settle()
            step(s, "web", edit, helper: "codex")
            step(s, "shop-api", edit)
            s.run(2)
            pictures[label] = s.snap(label)
            let list = s.engine.state()["several"] as? [[String: Any]] ?? []
            let chosen = list.filter { $0["chosen"] as? Bool == true }.compactMap { $0["name"] as? String ?? $0["value"] as? String }
            check("\(label): Auswahl", choice is String ? "Together" : "Codex", chosen.joined(separator: ", "),
                  chosen == [choice is String ? "Together" : "Codex"])
        }
        let same = pictures["Einer je Helfer"] == pictures["Codex zuerst"]
        check("zwei arbeiten, Codex zuerst", "eine Figur statt zwei", same ? "gleiches Bild" : "Bild anders", !same)
    }
}
