import AppKit

/// Die Tour für neue Nutzer: angeboten nach der ersten Meldung der Anmeldung,
/// Schritt für Schritt, in Deutsch und in der längsten Sprache.
extension Selftest {
    static func newUserTour() {
        for language in ["De", "Fr", "Zh"] { tour(language) }
    }

    private static func tour(_ language: String) {
        let s = Stage(["language_chosen": true, "language": language, "autostart_asked": false])
        s.engine.command(["cmd": "login_state", "on": false])
        s.run(1)
        check("\(language): neuer Nutzer", "die Begrüßung", s.now("peek"), s.now("peek") == "Tour")
        let picture = { (name: String) in
            picture("\(language) \(name)", Shots.scene(s.engine, s.frame, scale: 1, canvas: CGSize(width: 560, height: 300)))
        }
        picture("Begrüßung")
        s.engine.command(["cmd": "tour"])
        s.run(2)
        var steps: [String] = []
        var dimmed = false
        for _ in 0..<24 {
            let step = s.now("tour")
            guard !step.isEmpty else { break }
            if steps.last != step {
                steps.append(step)
                s.run(1.5)
                dimmed = dimmed || s.flag("tour_dim")
                picture("\(steps.count) \(step)")
            }
            if step == "Done" { break }
            s.engine.command(["cmd": "tour_next"])
            s.run(1.5)
        }
        let expected = ["Pages", "Jump", "Snip", "Aside", "Face", "Helpers", "Startup", "Settings", "Done"]
        check("\(language): Schritte", expected.joined(separator: " "), steps.joined(separator: " "), steps == expected)
        check("\(language): Penumbra", "während der Tour", dimmed ? "ja" : "nein", dimmed)
        s.engine.command(["cmd": "tour_next"])
        s.engine.command(["cmd": "open", "on": false])
        s.run(3)
        check("\(language): danach", "zu, keine Tour mehr", "\(s.now("tour")) offen \(s.flag("expanded"))",
              s.now("tour").isEmpty && !s.flag("expanded"))
        s.expectRest("\(language): nach der Tour")
    }
}
