import AppKit

/// Mehrere Player zugleich: der Knopf auf der Musikseite und wer gezeigt wird.
extension Selftest {
    /// Zeilen, wie der Adapter sie schreibt, durch den echten Medien-Dienst.
    private static func tell(_ s: Stage, _ players: [(pid: Int, title: String, playing: Bool)]) {
        let list = players.map { p in
            #"{"processIdentifier":\#(p.pid),"bundleIdentifier":"com.apple.\#(p.pid == 1 ? "Music" : "QuickTimePlayerX")","title":"\#(p.title)","artist":"Band","durationMicros":200000000,"elapsedTimeMicros":10000000,"playing":\#(p.playing)}"#
        }
        s.bar.services.media.take(line: Data(#"{"type":"players","elected":2,"players":[\#(list.joined(separator: ","))]}"#.utf8))
        s.run(0.8)
    }

    static func players() {
        let s = Stage()
        s.settle()
        tell(s, [(1, "Erstes", true), (2, "Zweites", true)])
        s.engine.command(["cmd": "open", "on": true])
        s.engine.command(["cmd": "set", "settings": ["pages": ["music": true]]])
        s.engine.command(["cmd": "page", "page": "music"])
        s.run(1.5)
        let both = s.snap("Zwei Player")
        check("zwei Player", "beide bekannt, gezeigt wird der des Systems",
              "\(Int(s.number("players"))) Player, „\(s.now("track"))“", s.number("players") == 2 && s.now("track") == "Zweites")
        tell(s, [(1, "Erstes", false), (2, "Zweites", true)])
        check("der andere pausiert", "Anzeige bleibt", "„\(s.now("track"))“", s.now("track") == "Zweites")
        tell(s, [(2, "Zweites", true)])
        // Was das System danach meldet, gilt wieder wie mit nur einem.
        s.bar.services.media.take(line: Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.QuickTimePlayerX","title":"Zweites","artist":"Band","durationMicros":200000000,"playing":true}}"#.utf8))
        s.run(1)
        let one = s.snap("Ein Player")
        check("ein Player", "kein Knopf, dasselbe Lied", "\(Int(s.number("players"))) Player, „\(s.now("track"))“, Bild \(one == both ? "gleich" : "anders")",
              s.number("players") == 0 && s.now("track") == "Zweites" && one != both)
    }
}
