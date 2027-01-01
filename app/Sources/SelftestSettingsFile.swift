import AppKit

extension Selftest {
    /// Sichern und Laden durch dieselben Aufrufe wie die Knöpfe.
    static func settingsFile() {
        let s = Stage()
        let model = SettingsModel(bar: s.bar)
        s.settle()
        let file = Selftest.sand.appendingPathComponent("copy.json")
        let scale = { (s.engine.state()["settings"] as? [String: Any])?["scale"] as? Double ?? 0 }
        s.engine.command(["cmd": "set", "settings": ["scale": 1.25]])
        let saved = model.saveSettings(to: file)
        check("sichern", "saved", saved, saved == "saved")
        s.engine.command(["cmd": "set", "settings": ["scale": 1.0]])
        let loaded = model.loadSettings(from: file)
        check("laden", "loaded, Größe 1.25", "\(loaded), \(scale())", loaded == "loaded" && scale() == 1.25)
        try? Data("{}".utf8).write(to: file)
        let other = model.loadSettings(from: file)
        check("fremde Datei", "not_ours, nichts geändert", "\(other), \(scale())", other == "not_ours" && scale() == 1.25)
        let own = model.saveSettings(to: s.home.appendingPathComponent("settings.json"))
        check("zu den eigenen Daten", "not_saved", own, own == "not_saved")
        s.run(3)
        s.expectRest("Einstellungsdatei")
    }
}
