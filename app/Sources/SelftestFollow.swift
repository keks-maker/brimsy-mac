import AppKit

/// Versteckt und der Wechsel auf den anderen Bildschirm. Die Bildschirme sind
/// nachgestellt; das Fenster selbst zieht nur am echten Mac um.
extension Selftest {
    static func closedHidden() {
        let s = Stage(["minimal": true, "closed_hidden": true, "mascot": false])
        s.settle()
        let rest = s.snap("nichts")
        check("zugeklappt", "nichts zu sehen", "Höhe \(s.frame.body_h)", s.frame.body_h == 0)
        s.expectRest("versteckt")
        s.engine.pointer(0, CGPoint(x: CGFloat(s.frame.w) / 2, y: 12))
        s.run(1)
        check("Maus unter dem Rand", "bleibt fort", "Höhe \(s.frame.body_h)", s.frame.body_h == 0)
        s.engine.pointer(1)
        s.run(1)
        s.engine.pointer(0, CGPoint(x: CGFloat(s.frame.w) / 2, y: 1))
        s.run(1.5)
        s.snap("am Rand")
        check("Maus am oberen Rand", "öffnet", "Höhe \(s.frame.body_h)", s.frame.body_h > 100 && s.frame.open == 1)
        s.engine.pointer(1)
        s.run(4)
        s.expectRest("nach dem Schließen", like: rest)
        // Die erste Meldung der Lautstärke ist nur der Ausgangsstand.
        s.bar.services.audio.onVolume(0.5, false)
        s.settle()
        s.bar.services.audio.onVolume(0.4, false)
        s.run(0.8)
        s.snap("Meldung")
        check("eine Meldung", "zeigt sich", "Höhe \(s.frame.body_h)", s.frame.body_h >= 30)
        s.run(6)
        s.expectRest("nach der Meldung", like: rest)
    }

    static func followScreens() {
        let chosen = Stage()
        let model = SettingsModel(bar: chosen.bar)
        for monitor in ["mouse", "primary"] {
            model.monitor.wrappedValue = monitor
            let seen = chosen.bar.followSynced ?? "nichts"
            check("Monitorwahl " + monitor, "Beobachtung sofort neu", seen, seen == monitor)
        }
        let s = Stage()
        var asked: [[String: Any]] = []
        s.bar.services.follow = { asked.append($0) }
        func has(_ what: String) -> Bool { asked.contains { $0["do"] as? String == what } }
        let main = [0, 0, 1920, 1080], left = [-2560, -360, 0, 1080]
        s.settle()
        let rest = s.snap("hier")
        let full = s.frame.body_h
        s.engine.command(["cmd": "follow_see", "on": left, "here": main])
        s.run(0.05)
        check("Maus drüben", "erst nach einem Moment", has("follow_wait") ? "wartet" : "nichts", has("follow_wait"))
        s.run(0.5)
        s.engine.command(["cmd": "follow_step"])
        s.run(0.08)
        s.snap("geht hinaus")
        check("unterwegs", "kleiner", "Höhe \(s.frame.body_h)", s.frame.body_h < full)
        s.run(2)
        check("oben hinaus", "Umzug verlangt, nichts zu sehen", "\(has("follow_move")), Höhe \(s.frame.body_h)",
              has("follow_move") && s.frame.body_h == 0)
        s.engine.command(["cmd": "follow_moved"])
        s.run(0.08)
        s.snap("kommt herein")
        check("auf dem anderen", "kommt von oben", "Höhe \(s.frame.body_h)", s.frame.body_h > 0 && s.frame.body_h < full)
        s.run(3)
        s.expectRest("angekommen", like: rest)
        asked = []
        s.bar.services.audio.onVolume(0.5, false)
        s.settle()
        s.bar.services.audio.onVolume(0.4, false)
        s.run(0.5)
        check("eine Meldung steht", "höher als zu", "Höhe \(s.frame.body_h)", s.frame.body_h > full)
        s.engine.command(["cmd": "follow_see", "on": main, "here": left])
        s.run(0.6)
        s.engine.command(["cmd": "follow_step"])
        s.run(1)
        check("während einer Meldung", "bleibt", has("follow_move") ? "zieht um" : "bleibt", !has("follow_move"))
        s.run(12)
        check("danach", "meldet sich", has("follow_step") ? "ja" : "nein", has("follow_step"))
    }
}
