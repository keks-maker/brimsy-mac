import AppKit
import SwiftUI

/// Stand der Brücke für das Einstellungsfenster; Änderungen gehen als Befehl zurück.
final class SettingsModel: ObservableObject {
    let bar: BarController
    @Published var state: [String: Any] = [:]
    @Published var trusted = MenuBarWatch.trusted

    init(bar: BarController) {
        self.bar = bar
        reload()
    }

    func reload() {
        state = bar.engine.state()
        trusted = MenuBarWatch.trusted
    }

    func send(_ command: [String: Any]) {
        bar.engine.command(command)
        bar.services.sync(bar.prefs)
        bar.changed()
        reload()
    }

    /// Ein Schalter, der nur den Mac betrifft. Mit `ask` wird erst beim
    /// Einschalten um die Erlaubnis gefragt.
    func pref(_ path: WritableKeyPath<MacPrefs, Bool>, _ ask: ((@escaping (Bool) -> Void) -> Void)? = nil) -> Binding<Bool> {
        Binding(get: { [unowned self] in bar.prefs[keyPath: path] }, set: { [unowned self] on in
            let apply = { [unowned self] (v: Bool) in
                bar.prefs[keyPath: path] = v
                bar.prefs.save()
                bar.services.sync(bar.prefs)
                bar.changed()
                reload()
            }
            if on == bar.prefs[keyPath: path] { return }
            if on, let ask { ask(apply) } else { apply(on) }
        })
    }

    var german: Bool { state["lang"] as? String == "De" }
    func t(_ de: String, _ en: String) -> String { german ? de : en }

    var settings: [String: Any] { state["settings"] as? [String: Any] ?? [:] }
    var helpers: [[String: Any]] { state["helpers"] as? [[String: Any]] ?? [] }
    var custom: [[String: Any]] { state["custom"] as? [[String: Any]] ?? [] }
    var problem: String? { state["problem"] as? String }

    /// Ein Feld der Einstellungen, `path` mit Punkten.
    func binding<T>(_ path: String, _ fallback: T) -> Binding<T> {
        let keys = path.split(separator: ".").map(String.init)
        return Binding(
            get: { [unowned self] in
                var v: Any? = self.settings
                for k in keys { v = (v as? [String: Any])?[k] }
                return v as? T ?? fallback
            },
            set: { [unowned self] new in
                var patch: Any = new
                for k in keys.reversed() { patch = [k: patch] }
                self.send(["cmd": "set", "settings": patch])
            })
    }

    var monitor: Binding<String> {
        Binding(get: { [unowned self] in bar.prefs.monitor }, set: { [unowned self] v in
            bar.prefs.monitor = v
            bar.prefs.save()
            bar.changed()
            reload()
        })
    }
}
