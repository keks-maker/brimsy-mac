import AppKit
import XCTest

/// Der Umbau der Seitenleiste: keine Zeile und kein Zurücksetzen ging verloren.
final class SettingsPartsTests: XCTestCase {
    private func settings() -> (SettingsView, SettingsModel) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-parts-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 1000)
        let model = SettingsModel(bar: BarController(engine: engine))
        model.send(["cmd": "set", "settings": ["language_chosen": true, "language": "De"]])
        return (SettingsView(model: model, selected: "general"), model)
    }

    /// Alle Zeilen vor dem Umbau (Stand c304c2f), nach den damaligen Seiten.
    /// Nicht darin: die doppelten vier Zeilen zum Ausweichen bei den
    /// Tastenkürzeln, Zeilen, die nur eine Unterseite öffnen, und die Version.
    private static let before: [String: [String]] = [
        "behaviour": [
            "Notch öffnen",
            "Notch schließen",
            "Letzte Seite merken",
            "Bei Berührung vergrößern",
            "Notch kurz wegschieben",
            "Immer ausweichen: Maustaste",
            "Immer ausweichen: Tastenkürzel",
            "Abstand beim Ausweichen",
            "Bei der Anmeldung starten",
            "Sprache",
            "Einstellungsdatei",
            "Die Datei enthält, wie Brimsy aussieht und sich verhält. Persönliches steht nicht darin: keine Aufgaben, Notizen oder Zwischenablage und keine Namen, die Sie eingegeben haben. Beim Laden bleibt, was zu diesem Mac gehört, unverändert: der Monitor, der Start bei der Anmeldung, verbundene Helfer, Rex, was eine Freigabe braucht und was online geht. Vorher wird eine Kopie Ihrer Einstellungen im Datenordner abgelegt.",
        ],
        "hiding": [
            "Auf Bildschirmfotos verbergen",
            "Im Vollbild verbergen",
        ],
        "shortcuts": [
            "Ab Werk ist nichts belegt. Ein Kürzel braucht zwei Sondertasten oder eine F-Taste.",
            "Notch öffnen",
            "Notch schließen",
            "Einstellungen",
            "Musik und Video",
            "Pomodoro",
            "Wasser",
            "Ablage",
            "Aufgaben",
            "Geräte",
            "Zwischenablage",
            "Agenten",
            "Kalender",
            "Nicht stören",
            "Timer",
            "Minimal",
            "Mikrofon stummschalten",
            "Trinken eintragen",
            "Neue Aufgabe",
        ],
        "display": [
            "Bildschirm für die Notch",
            "Menüleiste nicht verdecken",
        ],
        "look": [
            "Stil Klassisch Rauchglas Milchglas Liquid Glass Hell Rusty Files",
            "Fertige Varianten Standard Graphit Ohne Rand Kontur",
            "Erweitert",
        ],
        "size": [
            "Größe der Notch",
            "Breite der offenen Notch",
            "Akkusymbol",
            "Geschlossene Notch",
            "Akkustand zeigen",
        ],
        "clock": [
            "Zeitformat",
            "Datumsformat",
            "Datum neben der Uhrzeit",
        ],
        "mascot": [
            "Maskottchen",
            "Maskottchen Bolitas Michi Pixel Buh Kero Ollie Nimbi Piks Zwicki Bibi",
            "Farbe",
            "Name",
            "Kommt nach",
            "Wobei das Maskottchen mitmacht",
        ],
        "pages": [
            "Die Pfeile ändern die Reihenfolge. Mindestens eine Seite bleibt immer aktiv.",
        ],
        "music": [
            "Songtexte",
            "Equalizer",
            "Laufender Song",
            "Videovorschau",
            "Ersatzsteuerung für Musik und Spotify",
        ],
        "pomodoro": [
            "Vorlage",
            "Fokus",
            "Kurze Pause",
            "Lange Pause",
            "Lange Pause nach",
            "Name der Arbeitsphase",
            "Name der Pause",
            "Name der langen Pause",
            "Leer lassen, um den üblichen Namen zu verwenden.",
            "Pausen starten von selbst",
            "Fokus startet von selbst",
            "Beim Start von Brimsy beginnen",
            "Meldung in der Notch",
            "Ton",
        ],
        "water": [
            "Tagesziel",
            "Menge pro Klick auf „Trinken“",
            "Erinnerungen",
            "Erinnern ab",
            "Erinnern bis",
            "Erinnern alle",
        ],
        "shelf": [
            "Downloads automatisch ablegen",
            "Ablageplatz beim Ziehen zeigen",
            "Die Ablage merkt sich, wo jede Datei liegt, keine Kopie: bis zu 100. Ist sie voll, machen die ältesten Downloads Platz; was Sie selbst ablegen, bleibt. Entfernen Sie hier eine, bleibt sie auf Ihrem Mac.",
        ],
        "todo": [
            "An fällige Aufgaben erinnern",
            "Erneut erinnern nach",
        ],
        "devices": [
            "Akkus oben in der Notch zeigen",
            "Mäuse, Tastaturen, Kopfhörer und Controller. Brimsy fragt nur, wie viel Akku sie noch haben, und nichts verlässt den Mac. Manche Geräte melden ihren Akkustand nicht und fehlen deshalb auf der Seite. Ohne die Seite werden keine Akkus gelesen.",
            "Bei schwachem Akku warnen",
            "Warnen bei",
            "Anzeigen, ob Logitech-Geräte laden",
        ],
        "clipboard": [
            "Kopiertes merken",
            "Verlauf nach dem Beenden behalten",
            "Auch Bilder merken",
            "Was Passwortmanager als privat markieren, kommt nie in den Verlauf, und nichts verlässt den Mac. Bilder liegen in einem eigenen Ordner von Brimsy, der beim Beenden geleert wird, außer Sie behalten den Verlauf.",
        ],
        "agent_page": [
            "Jeder verbundene Helfer hat seinen Platz, mit eigenem Maskottchen, das tut, was er tut. Bei mehreren zeigt ein Klick auf einen alles von ihm.",
            "Verbinden Sie zuerst einen Helfer, unter „KI-Helfer“.",
        ],
        "calendar": [
            "Termine aus dem Kalender zeigen",
            "Kalender hinzufügen",
            "So finden Sie die Adresse",
            "Vor Terminen erinnern",
        ],
        "dnd": [
            "Nicht stören",
            "KI-Helfer",
            "Maskottchen",
            "Mac und Geräte",
            "Erinnerungen",
            "Töne",
            "Anzeigen zu Lautstärke, Helligkeit und Ihren Bildschirmfotos erscheinen immer. „Nicht stören“ lässt sich auch per Tastenkürzel ein- und ausschalten.",
        ],
        "apps": [
            "Anzeigedauer",
            "Bildschirmfotos in der Notch zeigen",
        ],
        "macdevices": [
            "Ladegerät",
            "Geräte",
            "Internet",
            "Mikrofon in Benutzung",
        ],
        "sound": [
            "Ton der Meldungen",
        ],
        "huds": [
            "Lautstärke",
            "Helligkeit",
            "Mikrofon",
            "Feststelltaste",
            "Tastatursprache",
            "Sind Feststelltaste und Tastatursprache aus, beobachtet Brimsy die Tastatur nicht mehr.",
        ],
        "breaks": [
            "An Bewegung erinnern",
        ],
        "links": [
            "Verbinden Sie einen KI-Helfer: Die Notch zeigt, was er gerade tut, ein Maskottchen spielt es nach, und Sie bekommen eine Meldung, wenn er fertig ist oder Sie braucht. Eine Session ist ein laufendes Gespräch mit einem KI-Helfer.",
            "Claude Code",
            "Codex",
            "Cursor",
            "GitHub Copilot",
            "Antigravity",
            "Qwen Code",
            "Junie",
            "Factory Droid",
            "Hermes Agent",
            "Fügt den Einstellungen jedes Helfers ein paar Zeilen hinzu (vorher entsteht eine Sicherung) und entfernt sie beim Ausschalten. Brimsy nutzt nur die Art des Schritts und den Ordnernamen; alles andere wird verworfen.",
            "Eigenes Werkzeug hinzufügen",
            "Fertige Sessions weiter anzeigen",
            "Terminals aus Rex anzeigen und bedienen",
        ],
        "agents": [
            "Verbinden Sie zuerst einen Helfer, oben unter Verbindungen.",
        ],
        "about": [
            "Rundgang",
            "Problem melden",
            "Website",
            "Datenordner",
            "Original: Brimsy für Windows von LucasDelcloo",
            "Basiert auf Notchi",
            "Brimsy (MIT)",
            "Enthaltene Bibliotheken",
            "mediaremote-adapter (BSD-3-Clause)",
            "Sparkle (MIT)",
            "SwiftTerm (MIT)",
        ],
        "news": [
            "Was ist neu",
        ],
    ]

    /// Wohin die alten Seiten gezogen sind; alle anderen heißen wie zuvor.
    private static let moved = [
        "behaviour": "general", "display": "general", "hiding": "opening", "size": "closed", "clock": "closed",
        "music": "music", "dnd": "notices", "apps": "mac", "sound": "notices", "breaks": "notices",
        "macdevices": "mac", "huds": "mac", "links": "ai", "agents": "ai",
    ]

    /// Zeilen, die nicht mit ihrer alten Seite gezogen sind.
    private static let apart: [String: String] = [
        "behaviour|Notch öffnen": "opening", "behaviour|Notch schließen": "opening",
        "behaviour|Letzte Seite merken": "opening", "behaviour|Bei Berührung vergrößern": "opening",
        "behaviour|Notch kurz wegschieben": "opening", "behaviour|Immer ausweichen: Maustaste": "opening",
        "behaviour|Immer ausweichen: Tastenkürzel": "opening", "behaviour|Abstand beim Ausweichen": "opening",
        "size|Größe der Notch": "look", "size|Breite der offenen Notch": "look",
        "music|Equalizer": "closed", "music|Laufender Song": "closed", "music|Videovorschau": "closed",
        "apps|Anzeigedauer": "notices",
    ]

    /// Zeilen, die heute anders heißen.
    private static let renamed = ["size|Geschlossene Notch": "Form"]

    /// Die alten Teile mit ihrem damaligen Namen, deutsch und englisch.
    private static let oldNames: [String: (String, String)] = [
        "behaviour": ("Verhalten", "Behaviour"), "hiding": ("Notch ausblenden", "Hide the notch"),
        "shortcuts": ("Tastenkürzel", "Shortcuts"), "display": ("Anzeige", "Display"), "look": ("Aussehen", "Look"),
        "size": ("Größe und Inhalt", "Size and content"), "clock": ("Datum und Uhrzeit", "Date and time"),
        "mascot": ("Maskottchen", "Mascot"), "pages": ("Seiten ein- und ausschalten", "Order and visibility"),
        "music": ("Musik und Video", "Music & video"), "pomodoro": ("Pomodoro", "Pomodoro"), "water": ("Wasser", "Water"),
        "shelf": ("Ablage", "Shelf"), "todo": ("Aufgaben", "Tasks"), "devices": ("Geräte", "Devices"),
        "clipboard": ("Zwischenablage", "Clipboard"), "agent_page": ("Agenten", "Agents"), "calendar": ("Kalender", "Calendar"),
        "dnd": ("Nicht stören", "Do not disturb"), "apps": ("Dauer und Bildschirmfotos", "Apps and snips"),
        "macdevices": ("Mac und Geräte", "Mac and devices"), "sound": ("Ton", "Sound"),
        "huds": ("Lautstärke und Tasten", "Volume and keys"), "breaks": ("Pausen", "Breaks"),
        "links": ("Verbindungen", "Connections"), "agents": ("Meldungen und Maskottchen", "Notices and mascot"),
        "about": ("Version", "Version"), "news": ("Was ist neu", "What's new"),
    ]

    /// Wo eine Zeile von damals heute steht, als "Eintrag|Titel".
    private func today(_ part: String, _ title: String) -> String {
        (Self.apart[part + "|" + title] ?? Self.moved[part] ?? part) + "|" + (Self.renamed[part + "|" + title] ?? title)
    }

    func testEveryRowOfBeforeIsThereExactlyOnce() {
        let (view, _) = settings()
        var expected: [String: Int] = [:]
        for (part, titles) in Self.before {
            for title in titles {
                expected[today(part, title), default: 0] += 1
            }
        }
        var there: [String: Int] = [:]
        for part in view.parts {
            for row in part.cards().flatMap(\.rows) where row.opens == nil {
                there[part.id + "|" + row.id, default: 0] += 1
            }
        }
        for (key, count) in expected {
            XCTAssertEqual(count, 1, key)
            XCTAssertEqual(there[key], 1, key)
        }
        // Auch nirgends sonst ein zweites Mal.
        let titles = Dictionary(grouping: expected.keys) { String($0.drop { $0 != "|" }) }
        for (title, keys) in titles {
            XCTAssertEqual(there.filter { $0.key.hasSuffix(title) }.count, keys.count, title)
        }
        // Zwei gleiche Titel in einem Eintrag träfen beim Springen dieselbe Zeile.
        XCTAssertEqual(there.filter { $0.value > 1 }.map(\.key), [])
    }

    func testTheSidebarHasItsElevenEntries() {
        let (view, _) = settings()
        XCTAssertEqual(view.parts.filter { $0.parent == nil }.map(\.id),
                       ["general", "opening", "look", "closed", "mascot", "pages", "notices", "mac", "ai", "shortcuts", "about"])
        XCTAssertEqual(view.parts.first { $0.id == "news" }?.parent, "about")
        XCTAssertEqual(view.parts.first { $0.id == "about" }?.cards().flatMap(\.rows).compactMap(\.opens), ["news"])
    }

    func testEveryResettableKeyBelongsToExactlyOneEntry() {
        let (view, _) = settings()
        let before = """
            hover hover_close keep_place lift_on_hover aside hide_fullscreen hide_in_capture shortcuts style frost_glass
            liquid_glass classic_look smoke_look light_look follow_rusty_alone scale notch_width minimal closed_hidden
            closed_battery battery_style clock_date time_format date_format mascot mascot_after_s mascot_kind mascot_tint
            mascot_name agent_mascots mascot_mood mascot_own pages lyrics_online equalizer video_thumb closed_cover
            closed_music pomodoro water shelf_downloads shelf_hint todo devices keep_clipboard clip_images agent_page
            claude_limits appointment_notice dnd dnd_holds note_time snip_notice notices in_use_dot alert_sound huds
            moves agent_sessions agents
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        // Das Kürzel zum Ausweichen ist ein Teil von „shortcuts“ und steht bei seiner Zeile.
        XCTAssertEqual(view.parts.flatMap(\.keys).sorted(), (before + ["shortcuts.aside"]).sorted())
        XCTAssertEqual(view.parts.first { $0.keys.contains("shortcuts.aside") }?.id, "opening")
        for part in view.parts { XCTAssertFalse(view.changed(part), part.id) }
    }

    func testResettingShortcutsKeepsWhatAnotherEntryShows() {
        let (view, model) = settings()
        let part = { (id: String) in view.parts.first { $0.id == id }! }
        let keys = { model.settings["shortcuts"] as? [String: String] ?? [:] }
        let both = ["open": "Ctrl+Alt+N", "aside": "Ctrl+Alt+B"]
        model.send(["cmd": "set", "settings": ["shortcuts": both]])
        XCTAssertEqual(keys(), both)
        XCTAssertTrue(view.changed(part("shortcuts")))
        XCTAssertTrue(view.changed(part("opening")))

        var before = model.settings
        view.reset(part("shortcuts").keys)
        XCTAssertEqual(keys(), ["aside": "Ctrl+Alt+B"])
        XCTAssertFalse(view.changed(part("shortcuts")))
        view.reset(part("shortcuts").keys, like: before)
        XCTAssertEqual(keys(), both)

        before = model.settings
        view.reset(part("opening").keys)
        XCTAssertEqual(keys(), ["open": "Ctrl+Alt+N"])
        XCTAssertFalse(view.changed(part("opening")))
        view.reset(part("opening").keys, like: before)
        XCTAssertEqual(keys(), both)
    }

    /// Die Suche nach dem Namen eines alten Teils zeigt alle Zeilen, die er hatte.
    func testTheSearchStillFindsTheOldNames() {
        let (view, model) = settings()
        XCTAssertEqual(Set(Self.oldNames.keys), Set(Self.before.keys))
        let titles = { () -> [String: [String]] in
            Dictionary(uniqueKeysWithValues: view.parts.map { p in (p.id, p.cards().flatMap(\.rows).map(\.title)) })
        }
        let german = titles()
        model.send(["cmd": "set", "settings": ["language": "En"]])
        let english = titles()
        for (id, rows) in german { XCTAssertEqual(rows.count, english[id]?.count, id) }
        for lang in ["De", "En"] {
            model.send(["cmd": "set", "settings": ["language": lang]])
            for (old, rows) in Self.before {
                let name = lang == "De" ? Self.oldNames[old]!.0 : Self.oldNames[old]!.1
                let found = Set(view.search(name).flatMap { part, cards in cards.flatMap(\.rows).map { part.id + "|" + $0.title } })
                var wanted = rows.map { today(old, $0) }
                // Die Versionszeile trägt die Nummer und steht deshalb nicht in `before`.
                if old == "about" { wanted += german["about"]!.filter { $0.hasPrefix("Brimsy for Mac") }.map { "about|" + $0 } }
                for key in wanted {
                    let part = String(key.prefix { $0 != "|" }), title = String(key.drop { $0 != "|" }.dropFirst())
                    guard let at = german[part]?.firstIndex(of: title) else { XCTFail(key); continue }
                    let shown = lang == "De" ? title : english[part]![at]
                    XCTAssertTrue(found.contains(part + "|" + shown), "\(name): \(part)|\(shown)")
                }
            }
        }
    }

    /// Die teuren Zeilen behalten ihren Stempel, wenn sich Fremdes ändert.
    func testCostlyRowsKeepTheirStamp() throws {
        let (view, model) = settings()
        let claude = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]))
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        model.send(["cmd": "link", "helper": "claude", "on": true])
        let stamps = { () -> [[AnyHashable]?] in
            let rows = { (id: String) in view.parts.first { $0.id == id }!.cards().flatMap(\.rows) }
            let helpers = model.helpers.compactMap { $0["name"] as? String }
            let helperRows = rows("ai").filter { helpers.contains($0.title) }
            let lookRows = rows("look").filter { $0.title.hasPrefix("Stil ") || $0.title.hasPrefix("Fertige Varianten") }
            XCTAssertEqual(helperRows.count, helpers.count)
            XCTAssertEqual(lookRows.count, 2)
            return (helperRows + lookRows).map(\.stamp)
        }
        let before = stamps()
        XCTAssertFalse(before.contains { $0 == nil })
        model.send(["cmd": "set", "settings": ["scale": 1.2, "dnd": true, "hover": "ClickOnly"]])
        XCTAssertEqual(stamps(), before)
        model.send(["cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi"])
        XCTAssertNotEqual(stamps(), before)
    }
}
