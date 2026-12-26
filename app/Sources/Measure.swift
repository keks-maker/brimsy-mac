import AppKit

/// Nur zum Messen (`BRIMSY_MEASURE=still|music|open` mit eigenem
/// `BRIMSY_HOME`): das Fenster zeichnet wie sonst, ist aber nicht zu sehen und
/// nimmt nichts an; die Musik ist eine Beispielquelle.
enum Measure {
    static let mode: String? = {
        let env = ProcessInfo.processInfo.environment
        return env["BRIMSY_HOME"]?.isEmpty == false ? env["BRIMSY_MEASURE"] : nil
    }()
    static var on: Bool { mode != nil }
    static var fakeMusic: Bool { mode == "music" || mode == "open" }

    static func start(_ engine: Engine, changed: @escaping () -> Void = {}) {
        if fakeMusic {
            engine.command(["cmd": "media", "session": [
                "app_id": "com.apple.Music", "app_name": "Musik", "title": "Paper Boats", "artist": "The Lanterns",
                "album": "Harbour", "duration": 3600, "position": 22, "playing": true, "can_prev": true, "can_next": true,
                "can_seek": true]])
        }
        if mode == "open" { engine.command(["cmd": "open", "on": true]) }
        if mode == "terminal" { openTerminal(engine, changed) }
    }

    /// `BRIMSY_MEASURE_PANE=<block>,<pid>` (ein eigenes Testterminal): die
    /// Karte dieser Sitzung wird angeklickt, das Terminal bleibt offen.
    private static func openTerminal(_ engine: Engine, _ changed: @escaping () -> Void) {
        let env = ProcessInfo.processInfo.environment
        let parts = (env["BRIMSY_MEASURE_PANE"] ?? "").split(separator: ",").map(String.init)
        guard parts.count == 2, let pid = Int(parts[1]), let server = env["REX_SERVER"] else { return }
        engine.command(["cmd": "rex", "on": true])
        engine.command(["cmd": "hook", "helper": "claude",
                        "json": #"{"session_id":"m","cwd":"/w/messen","hook_event_name":"UserPromptSubmit"}"#,
                        "rex": ["block": parts[0], "server": server, "pids": [pid]]])
        engine.command(["cmd": "open", "on": true])
        engine.command(["cmd": "page", "page": "agents"])
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let f = engine.frame(now: CACurrentMediaTime(), idle: 0)
            let card = CGPoint(x: CGFloat(f.w) / 2, y: 76)
            engine.pointer(2, card)
            engine.pointer(3, card)
            changed()
        }
    }
}
