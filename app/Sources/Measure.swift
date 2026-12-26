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

    static func start(_ engine: Engine) {
        if fakeMusic {
            engine.command(["cmd": "media", "session": [
                "app_id": "com.apple.Music", "app_name": "Musik", "title": "Paper Boats", "artist": "The Lanterns",
                "album": "Harbour", "duration": 3600, "position": 22, "playing": true, "can_prev": true, "can_next": true,
                "can_seek": true]])
        }
        if mode == "open" { engine.command(["cmd": "open", "on": true]) }
    }
}
