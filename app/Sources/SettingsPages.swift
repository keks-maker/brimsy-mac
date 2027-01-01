import AppKit
import SwiftUI

// MARK: Seiten (wie `sections.rs` der Vorlage)

extension SettingsView {
    /// Die Liste der Seiten und darunter je eine Unterseite (und der Kalender).
    var pageParts: [Part] {
        let part = { (id: String, page: String, title: String, icon: String, keys: [String], cards: @escaping () -> [Card]) in
            Part(id: id, title: title, icon: icon, keys: keys, parent: "pages", page: page, cards: cards)
        }
        let under = [
            part("music", "music", t("Musik und Video", "Music & video"), "music.note",
                 ["lyrics_online"], musicCards),
            part("pomodoro", "pomodoro", t("Pomodoro", "Pomodoro"), "timer", ["pomodoro"], pomodoroCards),
            part("water", "water", t("Wasser", "Water"), "drop", ["water"], waterCards),
            part("shelf", "shelf", t("Ablage", "Shelf"), "tray", ["shelf_downloads", "shelf_hint"], shelfCards),
            part("todo", "todo", t("Aufgaben", "Tasks"), "checklist", ["todo"], todoCards),
            part("devices", "devices", t("Geräte", "Devices"), "headphones", ["devices"], deviceCards),
            part("clipboard", "clipboard", t("Zwischenablage", "Clipboard"), "doc.on.clipboard",
                 ["keep_clipboard", "clip_images"], clipboardCards),
            part("agent_page", "agents", t("Agenten", "Agents"), "cpu", ["agent_page", "claude_limits"], agentPageCards),
        ]
        let calendar = calendarPart
        let list = Part(id: "pages", title: t("Seiten", "Pages"), icon: "square.stack", keys: ["pages"],
                        formerly: t("Seiten ein- und ausschalten", "Order and visibility"),
                        cards: { orderCards(under, calendar) })
        return [list] + under + [calendar]
    }

    static let pageKeys = ["music", "pomodoro", "water", "shelf", "todo", "devices", "clipboard", "agents"]

    func pageName(_ key: String) -> String {
        let names = ["music": ("Musik und Video", "Music & video"), "pomodoro": ("Pomodoro", "Pomodoro"), "water": ("Wasser", "Water"),
                     "shelf": ("Ablage", "Shelf"), "todo": ("Aufgaben", "Tasks"), "devices": ("Geräte", "Devices"),
                     "clipboard": ("Zwischenablage", "Clipboard"), "agents": ("Agenten", "Agents")]
        return names[key].map { t($0.0, $0.1) } ?? key
    }

    /// Wozu eine Seite da ist.
    private func pageDoes(_ key: String) -> String {
        let does = [
            "music": ("Steuerung und Liedtext", "Controls and the song's lyrics"),
            "pomodoro": ("Fokus, Timer und Stoppuhr", "Focus, timer and stopwatch"),
            "water": ("Was Sie trinken, mit Erinnerung", "What you drink, with reminders"),
            "shelf": ("Dateien griffbereit beim Arbeiten", "Files at hand while you work"),
            "todo": ("Aufgaben mit Datum und Erinnerung", "Your tasks, with date and reminder"),
            "devices": ("Der Akku Ihrer Geräte", "The battery of your devices"),
            "clipboard": ("Kopierte Texte und Bilder", "The texts and images you copied"),
            "agents": ("Was jeder KI-Helfer gerade tut", "What each AI helper is doing"),
        ]
        return does[key].map { t($0.0, $0.1) } ?? ""
    }

    /// Unter diesen Namen standen die Schalter früher auch auf den Seiten selbst.
    private func formerSwitch(_ key: String) -> String {
        switch key {
        case "devices": t("Seite „Geräte“ zeigen", "Devices page") + " " + t("Jedes Gerät mit seinem Akku", "Lists each one with its battery")
        case "agents": t("Seite anzeigen", "Show the page") + " " + t("Ihre Helfer, was sie tun und verbrauchen", "Your helpers, what they do and what they use")
        default: ""
        }
    }

    private func orderCards(_ under: [Part], _ calendar: Part) -> [Card] {
        let order: [String] = model.value("pages.order", Self.pageKeys)
        let on = order.filter { model.value("pages." + $0, false) }
        let move = { (i: Int, by: Int) in
            var next = order
            next.swapAt(i, i + by)
            model.send(["cmd": "set", "settings": ["pages": ["order": next]]])
        }
        var rows = order.enumerated().map { i, key in
            let name = pageName(key)
            var row = Row(name, hint: pageDoes(key), keywords: formerSwitch(key)) {
                HStack(spacing: 10) {
                    Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                        .accessibilityLabel(model.t("{0} nach oben", "Move {0} up", name))
                    Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == order.count - 1)
                        .accessibilityLabel(model.t("{0} nach unten", "Move {0} down", name))
                    // Eine Seite bleibt immer an.
                    Toggle("", isOn: model.binding("pages." + key, false)).labelsHidden().toggleStyle(.switch)
                        .disabled(on == [key])
                        .accessibilityLabel(model.t("Seite „{0}“ anzeigen", "Show the {0} page", name))
                }
                .buttonStyle(.borderless)
            }
            // Ohne eigene Einstellungen kein Klickziel.
            if let sub = under.first(where: { $0.page == key }) {
                row.opens = sub.id
                row.icon = sub.icon
            }
            return row
        }
        rows.append(note("Die Pfeile ändern die Reihenfolge. Mindestens eine Seite bleibt immer aktiv.",
                         "Use the arrows to change the order. At least one page always stays on."))
        var planner = Row(calendar.title,
                          hint: t("Öffnet sich mit einem Klick auf Datum und Uhrzeit in der offenen Notch",
                                  "Opens with a click on the date and time in the open notch"),
                          keywords: t("Termine und die Erinnerung davor", "Your events, and a notice before them")) {
            EmptyView()
        }
        planner.opens = calendar.id
        planner.icon = calendar.icon
        return [Card(rows: rows), Card(title: t("Ohne Seite", "Without a page"), rows: [planner])]
    }

    private func shelfCards() -> [Card] {
        let page = model.value("pages.shelf", true)
        var rows = [
            Row(t("Downloads automatisch ablegen", "Downloads on the shelf"),
                hint: page ? t("Jede heruntergeladene Datei, sobald sie fertig ist", "Every file you download, as soon as it's done")
                    : t("Die Seite ist ausgeschaltet", "Its page is off"),
                more: t("macOS fragt nach dem Ordner Downloads.", "macOS asks for the Downloads folder.")) {
                Toggle("", isOn: model.downloads).labelsHidden().toggleStyle(.switch).disabled(!page)
            },
        ]
        let watch = model.bar.services.downloads
        if model.downloadsRefused == .missing || watch.missing {
            // Beim Einschalten bleibt der Schalter aus; nur eine laufende Ablage macht von selbst weiter.
            let hint = watch.missing
                ? t("Sobald es ihn wieder gibt, geht es weiter.", "It goes on once the folder is back.")
                : t("Legen Sie ihn an und schalten Sie den Schalter dann erneut ein.", "Create it, then turn the switch on again.")
            rows.append(Row(t("Den Ordner Downloads gibt es nicht.", "There is no Downloads folder."), hint: hint) {
                EmptyView()
            })
        } else if model.downloadsRefused == .denied || watch.denied {
            rows.append(permission(t("macOS erlaubt den Zugriff auf Downloads nicht.", "macOS does not allow access to Downloads."),
                                   "FilesAndFolders"))
        }
        rows.append(toggle("Ablageplatz beim Ziehen zeigen", "Show where to drop", "shelf_hint",
                           hint: page ? t("Die Notch kommt hervor, wenn Sie eine Datei ziehen", "The notch comes out when you drag a file")
                               : t("Die Seite ist ausgeschaltet", "Its page is off"),
                           enabled: page))
        let most = model.state["shelf_max"] as? Int ?? 100
        let text = model.t("Die Ablage merkt sich, wo jede Datei liegt, keine Kopie: bis zu {0}. Ist sie voll, machen die ältesten Downloads Platz; was Sie selbst ablegen, bleibt. Entfernen Sie hier eine, bleibt sie auf Ihrem Mac.",
                           "The shelf remembers where each file is, not a copy: up to {0}. When it is full, the oldest downloads make room; what you put there yourself stays. Taking one off here does not delete it from your Mac.",
                           "\(most)")
        rows.append(info(text))
        return [Card(rows: rows)]
    }

    private func clipboardCards() -> [Card] {
        [Card(rows: [
            switchRow(t("Kopiertes merken", "Read what you copy"),
                      hint: t("Zeigt auf der Seite „Zwischenablage“, was Sie kopieren. Vertraulich Markiertes nie; macOS fragt womöglich nach.",
                              "macOS may ask. Copies marked as confidential are never recorded."),
                      mac: true, model.pref(\.clipboard)),
            toggle("Verlauf nach dem Beenden behalten", "Save clipboard history", "keep_clipboard", false,
                   hint: t("Sonst wird er beim Beenden von Brimsy gelöscht", "Otherwise it's cleared when Brimsy closes")),
            toggle("Auch Bilder merken", "Images in the clipboard", "clip_images",
                   hint: t("Screenshots und kopierte Bilder, neben den Texten", "Screenshots and copied images, next to the texts")),
            note("Was Passwortmanager als privat markieren, kommt nie in den Verlauf, und nichts verlässt den Mac. Bilder liegen in einem eigenen Ordner von Brimsy, der beim Beenden geleert wird, außer Sie behalten den Verlauf.",
                 "Anything password managers mark as private never enters the history, and nothing leaves your Mac. Images wait in a folder of Brimsy's own, which is emptied on closing unless you save the history."),
        ])]
    }

    private func musicCards() -> [Card] {
        let lyrics = Card(rows: [
            toggle("Songtexte", "Lyrics", "lyrics_online",
                   hint: t("Synchrone Texte auf der Seite „Musik“", "Synced lyrics on the Music page"),
                   more: t("Dafür sendet Brimsy Titel, Interpret, Album und Länge des Songs an LRCLIB.",
                           "To do this, Brimsy sends the song's title, artist, album and length to LRCLIB.")),
        ])
        var mac = [
            switchRow(t("Ersatzsteuerung für Musik und Spotify", "Control Music and Spotify with Automation"),
                      hint: t("Nur einschalten, wenn die Knöpfe auf der Musikseite nicht wirken. macOS fragt beim ersten Mal.",
                              "Only needed if the adapter fails. macOS asks the first time."),
                      mac: true, model.pref(\.musicControl)),
        ]
        if model.bar.prefs.musicControl {
            mac.append(permission(t("Abgelehnt? In den Systemeinstellungen unter „Automation“ erlauben.", "Declined? Allow it under Automation."), "Automation"))
        }
        return [lyrics, Card(rows: mac)]
    }

    /// Was die geschlossene Notch zeigt, während Musik läuft: unter „Geschlossene Notch“.
    func closedMusicCard() -> Card {
        var rows = [songRow, toggle("Equalizer", "Equalizer", "equalizer",
                                    hint: t("Balken in der geschlossenen Notch, die sich mit der Musik bewegen", "Bars that move with the music"))]
        // Ohne Seite und Equalizer schaut niemand auf das, was läuft.
        if model.value("pages.music", true) || model.value("equalizer", true) {
            rows.append(toggle("Videovorschau", "Video thumbnail", "video_thumb",
                               hint: t("Ein Bild des Videos, das Sie ansehen", "A picture of the video you are watching")))
        }
        return Card(title: t("Wenn Musik läuft", "While music plays"), rows: rows,
                    formerly: t("Musik und Video", "Music & video"))
    }

    /// Cover und Titel als eine Auswahl, wie in der Vorlage.
    private var songRow: Row {
        let shown = Binding<Int>(
            get: { (model.value("closed_cover", true) ? 0 : 2) + (model.value("closed_music", true) ? 0 : 1) },
            set: { i in model.send(["cmd": "set", "settings": ["closed_cover": i < 2, "closed_music": i % 2 == 0]]) })
        return picker("Laufender Song", "Song", shown, [
            (0, t("Cover und Titel", "Cover and title")), (1, t("Nur das Cover", "Cover only")),
            (2, t("Nur der Titel", "Title only")), (3, t("Aus", "Off")),
        ], hint: t("Was die geschlossene Notch statt Akku und Uhr zeigt, während der Song läuft. Titel und Interpret verschwinden, solange ein Maskottchen daneben steht (etwa weil ein KI-Helfer arbeitet), auch bei „Nur der Titel“.",
                              "While it plays, instead of the battery and the clock. The title and the artist disappear while a mascot stands beside them (for example because an AI helper is working), even with “Title only”."))
    }

    func permission(_ title: String, _ pane: String) -> Row {
        Row(title, mac: true) {
            Button(t("Systemeinstellungen öffnen", "Open System Settings")) { SettingsModel.openPrivacy(pane) }
        }
    }

    // MARK: Pomodoro

    private var presetRow: Row {
        let names = model.state["pomodoro_presets"] as? [String] ?? []
        let choice = Binding<Int>(get: { model.state["pomodoro_preset"] as? Int ?? names.count },
                                  set: { i in if i < names.count { model.send(["cmd": "pomodoro_preset", "index": i]) } })
        let options = names.enumerated().map { ($0.offset, $0.element) } + [(names.count, t("Benutzerdefiniert", "Custom"))]
        return picker("Vorlage", "Preset", choice, options,
                      hint: t("Stellt alles auf einmal ein", "Sets everything at once"),
                      more: t("Wählen Sie eine, und die Zeiten, Namen und der automatische Start darunter werden ausgefüllt. Ändern Sie danach etwas, wird sie zu „Benutzerdefiniert“ und bleibt so.",
                              "Pick one and it fills in the durations, names and auto start below. Change anything afterwards and it becomes Custom, and stays the way you leave it."))
    }

    private func pomodoroCards() -> [Card] {
        let every = model.value("pomodoro.long_every", 4)
        let minutes = { (v: Int) in "\(v) min" }
        let phase = { (key: String, de: String, en: String) -> String in
            let own: String = model.value(key, "")
            return own.isEmpty ? t(de, en) : own
        }
        let frequency = { (v: Int) -> String in
            v == 0 ? t("Nie", "Never") : v == 1 ? t("1 Arbeitsphase", "Every time") : model.t("{0} Arbeitsphasen", "Every {0}", "\(v)")
        }
        return [
            Card(rows: [presetRow]),
            Card(title: t("Dauer", "Durations"), rows: [
                stepper(phase("pomodoro.focus_name", "Fokus", "Focus"), t("Eine Arbeitsphase", "One stretch of work"),
                        "pomodoro.focus_min", 25, 1...120, 5, minutes),
                stepper(phase("pomodoro.short_name", "Kurze Pause", "Short break"), t("Nach jeder Arbeitsphase", "After each one"),
                        "pomodoro.short_min", 5, 1...60, 1, minutes),
                stepper(phase("pomodoro.long_name", "Lange Pause", "Long break"),
                        t("Ab und zu statt der kurzen", "Instead of the short one, now and then"),
                        "pomodoro.long_min", 15, 1...60, 5, minutes, enabled: every > 0),
                stepper(t("Lange Pause nach", "Long break frequency"),
                        t("Anzahl der Arbeitsphasen bis zur langen Pause", "After how many stretches of work"),
                        "pomodoro.long_every", 4, 0...8, 1, frequency),
            ]),
            Card(title: t("Namen der Phasen", "Phase names"), rows: [
                text("Name der Arbeitsphase", "Focus name", "pomodoro.focus_name", placeholder: t("Fokus", "Focus")),
                text("Name der Pause", "Break name", "pomodoro.short_name", placeholder: t("Kurze Pause", "Short break")),
                text("Name der langen Pause", "Long break name", "pomodoro.long_name", placeholder: t("Lange Pause", "Long break")),
                note("Leer lassen, um den üblichen Namen zu verwenden.", "Leave it empty to use the usual name."),
            ]),
            Card(title: t("Automatischer Start", "Auto start"), rows: [
                toggle("Pausen starten von selbst", "Auto-start breaks", "pomodoro.auto_breaks", false,
                       hint: t("Sonst erst, wenn Sie auf Start drücken", "Otherwise it waits for you to press start")),
                toggle("Fokus startet von selbst", "Auto-start focus", "pomodoro.auto_focus", false,
                       hint: t("Sobald die Pause vorbei ist", "As soon as the break is over")),
                toggle("Beim Start von Brimsy beginnen", "Start when Brimsy opens", "pomodoro.start_on_launch", false,
                       hint: t("Die erste Arbeitsphase beginnt sofort", "Focus begins as soon as it starts")),
            ]),
            Card(title: t("Am Ende einer Phase", "When a phase ends"), rows: [
                toggle("Meldung in der Notch", "Notice in the notch", "pomodoro.open_on_end",
                       hint: t("Meldet, wenn Fokus oder Pause vorbei ist", "With a button to carry on")),
                toggle("Ton", "Sound", "pomodoro.sound",
                       hint: t("Der unter „Meldungen“ gewählte", "The one you chose under Notifications")),
            ]),
        ]
    }

    // MARK: Wasser, Aufgaben, Geräte

    private func waterCards() -> [Card] {
        let reminders = model.value("water.reminders", true)
        let from = model.value("water.from_hour", 9), to = model.value("water.to_hour", 20)
        let hour = { (v: Int) in "\(v):00" }
        return [
            Card(rows: [
                stepper(t("Tagesziel", "Daily goal"), t("Der Balken ist voll, wenn Sie es erreichen", "The bar is full when you reach it"),
                        "water.goal_ml", 1500, 250...5000, 250, { "\($0) ml" }),
                stepper(t("Menge pro Klick auf „Trinken“", "Sip size"), t("Was jeder Klick zur heutigen Trinkmenge zählt", "What each tap on Drink adds"),
                        "water.sip_ml", 250, 50...1000, 50, { "\($0) ml" }),
            ]),
            Card(rows: [
                toggle("Erinnerungen", "Reminders", "water.reminders",
                       hint: t("Eine Meldung in der Notch, dass Sie trinken sollen", "A nudge in the notch to drink"),
                       more: t("Die Zeit zählt ab dem letzten Trinken oder der letzten Erinnerung: Trinken Sie früher, verschiebt sich die nächste. Außerhalb der Zeiten unten bleibt es still.",
                               "The time counts from your last drink or the last reminder: drink earlier and the next one moves back. It stays quiet outside the hours below.")),
                stepper(t("Erinnern ab", "From"), t("Vor dieser Uhrzeit keine Erinnerung", "No reminders before this time"),
                        "water.from_hour", 9, 0...max(0, to - 1), 1, hour, enabled: reminders),
                stepper(t("Erinnern bis", "Until"), t("Nach dieser Uhrzeit keine Erinnerung", "And none after this one"),
                        "water.to_hour", 20, min(from + 1, 24)...24, 1, hour, enabled: reminders),
                stepper(t("Erinnern alle", "Every"), t("Seit dem letzten Trinken oder der letzten Erinnerung", "Since your last drink"),
                        "water.every_min", 60, 15...240, 15, { "\($0) min" }, enabled: reminders),
            ]),
        ]
    }

    private func todoCards() -> [Card] {
        [Card(rows: [
            toggle("An fällige Aufgaben erinnern", "\"It's time\" alerts", "todo.alerts",
                   hint: t("Eine Meldung, wenn eine Aufgabe fällig ist", "An alert when a task's time comes")),
            stepper(t("Erneut erinnern nach", "Snooze"), t("Wenn Sie in der Erinnerung „Später“ wählen", "How long it waits before it alerts again"),
                    "todo.snooze_min", 10, 1...60, 5, { "\($0) min" }, enabled: model.value("todo.alerts", true)),
        ])]
    }

    private func deviceCards() -> [Card] {
        // Ohne die Seite werden keine Akkus gelesen.
        let page = model.value("pages.devices", false)
        var charging = [switchRow(t("Anzeigen, ob Logitech-Geräte laden", "Charging over Bluetooth"),
                                  hint: t("Für Logitech-Geräte, die direkt per Bluetooth verbunden sind. Dafür fragt macOS nach der Bluetooth-Berechtigung. Wirkt, solange die Seite gezeigt wird.",
                                          "For Logitech devices connected directly over Bluetooth. macOS asks for the Bluetooth permission. Works while the page is shown."),
                                  mac: true, enabled: page, model.pref(\.deviceCharging))]
        if model.bar.prefs.deviceCharging, LogiBluetooth.denied {
            charging.append(permission(t("macOS erlaubt Brimsy Bluetooth nicht.", "macOS does not allow Brimsy to use Bluetooth."),
                                       "Bluetooth"))
        }
        return [
            Card(rows: [
                toggle("Akkus oben in der Notch zeigen", "Show in the bar", "devices.in_bar", false,
                       hint: t("Jedes Gerät mit Akkustand, am oberen Rand der offenen Notch", "With their battery, along the top of the notch"),
                       enabled: page),
                info(t("Mäuse, Tastaturen, Kopfhörer und Controller. Brimsy fragt nur, wie viel Akku sie noch haben, und nichts verlässt den Mac. Manche Geräte melden ihren Akkustand nicht und fehlen deshalb auf der Seite. Ohne die Seite werden keine Akkus gelesen.",
                       "Mice, keyboards, headphones and controllers. Brimsy only asks how much battery they have left, and nothing leaves your Mac. Not every device tells: the ones that don't are not listed. Without the page no batteries are read.")),
            ]),
            Card(title: t("Meldungen", "Notifications"), rows: [
                toggle("Bei schwachem Akku warnen", "Low battery alert", "devices.low_alert",
                       hint: t("Einmal, wenn ein Akku zur Neige geht", "Once, each time one runs low"), enabled: page),
                stepper(t("Warnen bei", "Alert below"), t("Sobald ein Gerät höchstens noch so viel Akku hat", "What the device has left"),
                        "devices.low_threshold", 20, 5...50, 5, { "\($0) %" }, enabled: page),
            ]),
            Card(rows: charging),
        ]
    }

    // MARK: Agenten

    private func agentPageCards() -> [Card] {
        let shown = model.value("pages.agents", true)
        var cards = [Card(rows: [
            info(t("Jeder verbundene Helfer hat seinen Platz, mit eigenem Maskottchen, das tut, was er tut. Bei mehreren zeigt ein Klick auf einen alles von ihm.",
                   "Every connected helper has its place, with its own mascot doing what it does. With several, click one to see all of it.")),
        ])]
        guard anyHelper else {
            cards.append(Card(rows: [note("Verbinden Sie zuerst einen Helfer, unter „KI-Helfer“.", "Connect a helper first, under AI helpers.")]))
            return cards
        }
        cards.append(Card(title: t("Zu jedem KI-Helfer zeigen", "For each one"), rows: [
            toggle("Wie voll das Gespräch ist", "Context", "agent_page.context",
                   hint: t("Ist es voll, fasst der KI-Helfer es zusammen", "How full the conversation is"),
                   more: t("Wie viel das Gespräch belegt und was hineinpasst, bevor der Helfer es zusammenfasst. Gegen Ende kann er Details vom Anfang vergessen.",
                           "How much the conversation takes up, and what fits before the helper sums it up. Close to the end it may forget details from the start."),
                   enabled: shown),
            toggle("Verbrauch Ihres Abos", "Usage limits", "agent_page.limits",
                   hint: t("Für fünf Stunden und die Woche", "For five hours and for the week"),
                   more: t("Wie viel von dem verbraucht ist, was Ihr Abo erlaubt, und wann es neu beginnt.",
                           "How much of what your plan allows is used, and when it starts again."),
                   enabled: shown),
            toggle("Verbrauchte Tokens", "Tokens", "agent_page.tokens",
                   hint: t("Heute und in den letzten fünf Stunden", "Today and in the last five hours"),
                   more: t("Tokens sind die Textstücke, nach denen KI-Helfer abrechnen. Gezählt werden die neuen von heute und der letzten fünf Stunden. Was ein Helfer nur noch einmal aus seinem Zwischenspeicher liest, zählt nicht mit, denn es kostet kaum etwas.",
                           "The new tokens of today and of the last five hours. What is read again from the cache is not counted, as it hardly costs anything."),
                   enabled: shown),
            note("Die Zahlen stammen aus dem, was Claude Code und Codex auf diesem Mac speichern. Brimsy schaut nach, solange die Seite offen ist, und nach einer Antwort, wenn es meldet, dass etwas fast voll ist. Es verwendet nicht, was geschrieben wurde, und sendet nichts. Von den anderen zeigt es, was sie tun. Bei mehreren Sessions im selben Ordner sieht es auch nach ihren Namen, um sie zu unterscheiden.",
                 "The figures come from what Claude Code and Codex keep on this Mac. Brimsy looks while the page is open, and after an answer if it warns you when one is nearly full. It does not use what was written, and sends nothing. For the others it shows what they are doing. With several sessions in the same folder it also looks up their names, to tell them apart."),
        ]))
        if linked("claude") {
            let full = model.value("agents.full", true)
            cards.append(Card(title: "Claude Code", rows: [
                toggle("Verbrauch bei Claude abfragen", "Read its limits", "claude_limits", false,
                       hint: t("Alle fünf Minuten, solange die Seite oder ein Terminal offen ist", "Asks Claude Code with /usage"),
                       more: t("Ihre Limits kennt Anthropic, nicht dieser Mac. Wenn Sie dies einschalten, führt Brimsy alle fünf Minuten den Befehl /usage von Claude Code aus, nur solange die Seite oder ein Terminal offen ist. Das kostet keine Tokens, und Brimsy sieht Ihre Anmeldung nicht. Gezählt wird alles, was Sie mit Ihrem Konto tun, auch in der Desktop-App. Nötig sind Claude Code für das Terminal, angemeldet (claude auth login), und ein Pro- oder Max-Abo.",
                               "Anthropic knows your limits, not this Mac. When you turn this on, Brimsy runs Claude Code's own /usage command every five minutes, only while the page or a terminal is open. It uses no tokens, and Brimsy does not see your sign-in. They count everything you do with your account, in the desktop app too. It needs Claude Code for the terminal, signed in (claude auth login), and a Pro or Max plan."),
                       enabled: (shown || full) && model.value("agent_page.limits", true)),
            ]))
        }
        return cards
    }

    func linked(_ id: String) -> Bool {
        model.helpers.contains { $0["id"] as? String == id && $0["linked"] as? Bool == true }
    }

    var anyHelper: Bool {
        model.helpers.contains { $0["linked"] as? Bool == true } || model.custom.contains { $0["on"] as? Bool == true }
    }

    var noneYet: Row {
        note("Verbinden Sie zuerst einen Helfer, oben unter Verbindungen.", "Connect a helper first, above under Connections.")
    }
}
