import AppKit
import EventKit
import SwiftUI

/// Stand der Brücke für das Einstellungsfenster; Änderungen gehen als Befehl zurück.
final class SettingsModel: ObservableObject {
    let bar: BarController
    @Published var state: [String: Any] = [:]
    @Published var trusted = MenuBarWatch.trusted
    /// Die Aktion, deren Tasten gerade aufgenommen werden.
    @Published var recording: String?
    /// Die zuletzt gehörte Melodie des Hinweistons.
    var tune = 0
    /// Die Regler unter "Erweitert" sind aufgeklappt.
    @Published var advanced = false
    /// "Charakter" auf der Seite "Figur" ist aufgeklappt.
    @Published var showsAntics = false
    /// Die aufgeklappte Gruppe der Animationen; offen ist höchstens eine.
    @Published var openDoes: String?
    /// macOS hat den Ordner Downloads verweigert.
    @Published var downloadsRefused: DownloadsWatch.Access?
    /// Was mit der Einstellungsdatei zuletzt geschah (`SettingsFile.swift`).
    @Published var fileStep: String?
    /// Die letzten Tasten taugten nicht.
    @Published var refused = false
    private var recorder: Any?
    /// „Jetzt suchen“; gesetzt von der App.
    var checkForUpdates: () -> Void = {}
    /// Die Bilder (`--shots`) zeigen auch die Kopie ohne Schreibrecht.
    var replaceable: () -> Bool = { Updater.replaceable() }

    init(bar: BarController) {
        self.bar = bar
        reload()
        NotificationCenter.default.addObserver(forName: Updater.changed, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
        // Die Stilbilder: die Brücke erfährt Hell/Dunkel erst nach der Ansicht.
        NotificationCenter.default.addObserver(forName: BarController.appearanceGiven, object: bar, queue: .main) { [weak self] _ in
            self?.reload()
        }
        for name in [MacServices.bluetoothChanged, MacServices.screenshotsChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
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

    private func savePrefs() {
        bar.prefs.save()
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
                savePrefs()
            }
            if on == bar.prefs[keyPath: path] { return }
            if on, let ask { ask(apply) } else { apply(on) }
        })
    }

    /// „Ein Foto von jedem Ausschnitt“: die Einstellung der Vorlage und, weil
    /// macOS dafür nach dem Ordner fragen kann, der Schalter des Macs.
    var snipPhoto: Binding<Bool> {
        Binding(get: { [unowned self] in bar.prefs.screenshots && value("snip_notice", true) },
                set: { [unowned self] on in
                    send(["cmd": "set", "settings": ["snip_notice": on]])
                    bar.prefs.screenshots = on
                    savePrefs()
                    // Der Schalter ist ein Klick: hier darf macOS fragen.
                    if on { bar.services.screenshots.ask() }
                })
    }

    var lang: String { state["lang"] as? String ?? "En" }
    var german: Bool { lang == "De" }
    /// `values` füllen `{0}`, `{1}`.
    func t(_ de: String, _ en: String, _ values: String...) -> String { L10n.text(lang, de, en, values) }

    var settings: [String: Any] { state["settings"] as? [String: Any] ?? [:] }
    var defaults: [String: Any] { state["defaults"] as? [String: Any] ?? [:] }
    var helpers: [[String: Any]] { state["helpers"] as? [[String: Any]] ?? [] }
    var custom: [[String: Any]] { state["custom"] as? [[String: Any]] ?? [] }
    var problem: String? { state["problem"] as? String }
    /// Kombinationen und Regler des gewählten Stils.
    var looks: [String: Any] { state["looks"] as? [String: Any] ?? [:] }
    /// Ändert sich mit jedem Look, damit die Vorschaubilder neu gezeichnet werden.
    var lookStamp: String {
        ["frost_glass", "liquid_glass", "classic_look", "smoke_look", "light_look"]
            .map { "\(settings[$0] ?? "")" }.joined() + "\(bar.darkGiven)"
    }

    func value<T>(_ path: String, _ fallback: T) -> T {
        var v: Any? = settings
        for k in path.split(separator: ".") { v = (v as? [String: Any])?[String(k)] }
        return v as? T ?? fallback
    }

    /// Ein Feld der Einstellungen, `path` mit Punkten.
    func binding<T>(_ path: String, _ fallback: T) -> Binding<T> {
        let keys = path.split(separator: ".").map(String.init)
        return Binding(
            get: { [unowned self] in value(path, fallback) },
            set: { [unowned self] new in
                var patch: Any = new
                for k in keys.reversed() { patch = [k: patch] }
                send(["cmd": "set", "settings": patch])
            })
    }

    var monitor: Binding<String> {
        Binding(get: { [unowned self] in bar.prefs.monitor }, set: { [unowned self] v in
            bar.prefs.monitor = v
            savePrefs()
        })
    }

    // MARK: Erlaubnisse

    func addCalendar(_ address: String) -> Int32 {
        let answer = bar.engine.addCalendar(address)
        bar.changed()
        reload()
        return answer
    }

    var calendarDenied: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return status == .denied || status == .restricted || status == .writeOnly
    }

    var calendar: Binding<Bool> {
        pref(\.calendar) { [weak self] apply in
            self?.bar.services.calendar.requestAccess { ok in
                apply(ok)
                self?.reload()
                self?.objectWillChange.send()
            }
        }
    }

    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Der Zugriff wird erst beim Einschalten erfragt; ohne ihn bleibt es aus.
    var downloads: Binding<Bool> {
        Binding(get: { [unowned self] in value("shelf_downloads", false) }, set: { [unowned self] on in
            downloadsRefused = nil
            let set = { [unowned self] (v: Bool) in send(["cmd": "set", "settings": ["shelf_downloads": v]]) }
            guard on else { return set(false) }
            DownloadsWatch.ask(DownloadsWatch.standardFolder()) { [weak self] access in
                if access == .ok { set(true) } else { self?.downloadsRefused = access }
            }
        })
    }

    // MARK: Anmeldung

    var login: Binding<Bool> {
        Binding(get: { [unowned self] in value("autostart", false) }, set: { [unowned self] on in
            LoginItem.set(on)
            // Wer hier schaltet, wird nicht mehr gefragt.
            send(["cmd": "set", "settings": ["autostart_asked": true]])
            send(["cmd": "login_state", "on": LoginItem.enabled])
        })
    }

    // MARK: Tastenkürzel

    var shortcuts: [String: String] { settings["shortcuts"] as? [String: String] ?? [:] }

    func record(_ action: String) {
        stopRecording()
        recording = action
        refused = false
        bar.hotkeys.pause(true)
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 53 {
                stopRecording()
            } else if let keys = KeyChord.text(code: Int(e.keyCode), flags: e.modifierFlags) {
                stopRecording()
                send(["cmd": "shortcut", "action": action, "keys": keys])
                refused = shortcuts[action] != keys
            }
            return nil
        }
    }

    func stopRecording() {
        guard let m = recorder else { return }
        NSEvent.removeMonitor(m)
        recorder = nil
        recording = nil
        bar.hotkeys.pause(false)
    }
}
