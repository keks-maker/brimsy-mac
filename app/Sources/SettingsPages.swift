import AppKit
import SwiftUI

// MARK: Seiten

extension SettingsView {
    var pageParts: [Part] {
        let group = t("Seiten", "Pages")
        return [
            Part(id: "order", group: group, title: t("Reihenfolge", "Order"), icon: "list.number",
                 keys: ["pages", "keep_clipboard", "clip_images", "shelf_downloads"], cards: orderCards),
            Part(id: "music", group: group, title: t("Musik", "Music"), icon: "music.note",
                 keys: ["lyrics_online", "equalizer", "video_thumb", "lyrics_mode"], cards: musicCards),
            Part(id: "pomodoro", group: group, title: "Pomodoro", icon: "timer", keys: ["pomodoro"], cards: pomodoroCards),
            Part(id: "water", group: group, title: t("Wasser", "Water"), icon: "drop", keys: ["water"], cards: waterCards),
            Part(id: "todo", group: group, title: t("Aufgaben", "Tasks"), icon: "checklist", keys: ["todo"], cards: todoCards),
            Part(id: "devices", group: group, title: t("Geräteakkus", "Device batteries"), icon: "headphones",
                 keys: ["devices"], cards: deviceCards),
        ]
    }

    private func orderCards() -> [Card] {
        let order: [String] = model.value("pages.order", Self.pageKeys)
        let on = order.filter { model.value("pages." + $0, false) }
        let move = { (i: Int, by: Int) in
            var next = order
            next.swapAt(i, i + by)
            model.send(["cmd": "set", "settings": ["pages": ["order": next]]])
        }
        let rows = order.enumerated().map { i, key in
            Row(pageName(key)) {
                HStack(spacing: 10) {
                    Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                    Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == order.count - 1)
                    // Eine Seite bleibt immer an.
                    Toggle("", isOn: model.binding("pages." + key, false)).labelsHidden().toggleStyle(.switch)
                        .disabled(on == [key])
                }
                .buttonStyle(.borderless)
            }
        }
        return [
            Card(rows: rows),
            Card(title: t("Ablage", "Shelf"), rows: shelfRows()),
            Card(title: t("Zwischenablage", "Clipboard"), rows: [
                switchRow(t("Kopien mitlesen", "Read what you copy"),
                          hint: t("macOS fragt womöglich nach. Vertraulich markierte Kopien werden nie aufgenommen.",
                                  "macOS may ask. Copies marked as confidential are never recorded."),
                          model.pref(\.clipboard)),
                toggle("Bilder aufnehmen", "Keep images", "clip_images"),
                toggle("Verlauf auf der Platte speichern", "Save the history on disk", "keep_clipboard", false),
            ]),
        ]
    }

    private func shelfRows() -> [Row] {
        var rows = [
            Row(t("Downloads auf die Ablage", "Downloads on the shelf"),
                hint: t("Jede heruntergeladene Datei, sobald sie fertig ist. macOS fragt nach dem Ordner Downloads.",
                        "Every file you download, as soon as it's done. macOS asks for the Downloads folder.")) {
                Toggle("", isOn: model.downloads).labelsHidden().toggleStyle(.switch)
                    .disabled(!model.value("pages.shelf", true))
            },
        ]
        let watch = model.bar.services.downloads
        if model.downloadsRefused == .missing || watch.missing {
            // Beim Einschalten bleibt der Schalter aus; nur eine laufende Ablage macht von selbst weiter.
            let hint = watch.missing
                ? t("Sobald es ihn wieder gibt, geht es weiter.", "It goes on once the folder is back.")
                : t("Lege ihn an und schalte den Schalter dann erneut ein.", "Create it, then turn the switch on again.")
            rows.append(Row(t("Den Ordner Downloads gibt es nicht.", "There is no Downloads folder."), hint: hint) {
                EmptyView()
            })
        } else if model.downloadsRefused == .denied || watch.denied {
            rows.append(permission(t("macOS erlaubt den Zugriff auf Downloads nicht.", "macOS does not allow access to Downloads."),
                                   "FilesAndFolders"))
        }
        return rows
    }

    private func musicCards() -> [Card] {
        var rows = [
            toggle("Songtexte von LRCLIB laden", "Fetch lyrics from LRCLIB", "lyrics_online",
                   hint: t("Sendet Titel, Interpret, Album und Länge an lrclib.net.", "Sends title, artist, album and length to lrclib.net.")),
            toggle("Equalizer in der Leiste", "Equalizer in the bar", "equalizer"),
            toggle("Vorschaubild von Videos in der Leiste", "Video thumbnail in the bar", "video_thumb"),
            switchRow(t("Musik und Spotify per Automation steuern", "Control Music and Spotify with Automation"),
                      hint: t("Nur nötig, falls der Adapter nicht geht. macOS fragt beim ersten Mal.",
                              "Only needed if the adapter fails. macOS asks the first time."),
                      model.pref(\.musicControl)),
        ]
        if model.bar.prefs.musicControl {
            rows.append(permission(t("Abgelehnt? Unter Automation erlauben.", "Declined? Allow it under Automation."), "Automation"))
        }
        return [Card(rows: rows)]
    }

    private func permission(_ title: String, _ pane: String) -> Row {
        Row(title) {
            Button(t("Systemeinstellungen öffnen", "Open System Settings")) { SettingsModel.openPrivacy(pane) }
        }
    }

    private func pomodoroCards() -> [Card] {
        [
            Card(rows: [
                numbers("Fokus", "Focus", "pomodoro.focus_min", 25, [15, 20, 25, 30, 45, 50, 60], "min"),
                numbers("Kurze Pause", "Short break", "pomodoro.short_min", 5, [3, 5, 10, 15], "min"),
                numbers("Lange Pause", "Long break", "pomodoro.long_min", 15, [10, 15, 20, 30], "min"),
                numbers("Lange Pause nach", "Long break after", "pomodoro.long_every", 4, [2, 3, 4, 5, 6], "×"),
            ]),
            Card(rows: [
                toggle("Pausen starten von selbst", "Breaks start by themselves", "pomodoro.auto_breaks", false),
                toggle("Fokus startet von selbst", "Focus starts by itself", "pomodoro.auto_focus", false),
                toggle("Beim Start loslaufen", "Start on launch", "pomodoro.start_on_launch", false),
                toggle("Am Ende aufklappen", "Open when it ends", "pomodoro.open_on_end"),
                toggle("Ton am Ende", "Sound at the end", "pomodoro.sound"),
            ]),
            Card(title: t("Eigene Namen", "Own names"), rows: [
                text("Name für Fokus", "Name for focus", "pomodoro.focus_name"),
                text("Name für kurze Pause", "Name for short break", "pomodoro.short_name"),
                text("Name für lange Pause", "Name for long break", "pomodoro.long_name"),
            ]),
        ]
    }

    private func waterCards() -> [Card] {
        [
            Card(rows: [
                numbers("Tagesziel", "Daily goal", "water.goal_ml", 1500, [1500, 2000, 2500, 3000], "ml"),
                numbers("Ein Schluck", "One sip", "water.sip_ml", 250, [150, 200, 250, 330, 500], "ml"),
            ]),
            Card(rows: [
                toggle("Erinnern", "Remind me", "water.reminders"),
                numbers("Abstand", "Every", "water.every_min", 60, [30, 45, 60, 90, 120], "min"),
                numbers("Ab", "From", "water.from_hour", 9, Array(6...12), t("Uhr", "h")),
                numbers("Bis", "Until", "water.to_hour", 20, Array(16...23), t("Uhr", "h")),
            ]),
        ]
    }

    private func todoCards() -> [Card] {
        let rows = [
            toggle("Bei fälligen Aufgaben melden", "Notify when a task is due", "todo.alerts"),
            numbers("Später erinnern in", "Remind again in", "todo.snooze_min", 10, [5, 10, 15, 30, 60], "min"),
        ]
        var events = [switchRow(t("Termine aus dem Kalender zeigen", "Show calendar events"),
                                hint: t("Der Kalender öffnet sich mit einem Klick auf Datum und Uhrzeit in der offenen Leiste.",
                                        "The calendar opens with a click on date and time in the open bar."),
                                model.calendar)]
        if model.calendarDenied {
            events.append(permission(t("macOS erlaubt Brimsy den Kalender nicht.", "macOS does not allow Brimsy to read the calendar."),
                                     "Calendars"))
        }
        return [Card(rows: rows), Card(title: t("Kalender", "Calendar"), rows: events)]
    }

    private func deviceCards() -> [Card] {
        var charging = [switchRow(t("Ladezustand über Bluetooth", "Charging over Bluetooth"),
                                  hint: t("Für Logitech-Geräte, die direkt per Bluetooth verbunden sind. Dafür fragt macOS nach der Bluetooth-Berechtigung. Wirkt, solange die Seite gezeigt wird.",
                                          "For Logitech devices connected directly over Bluetooth. macOS asks for the Bluetooth permission. Works while the page is shown."),
                                  model.pref(\.deviceCharging))]
        if model.bar.prefs.deviceCharging, LogiBluetooth.denied {
            charging.append(permission(t("macOS erlaubt Brimsy Bluetooth nicht.", "macOS does not allow Brimsy to use Bluetooth."),
                                       "Bluetooth"))
        }
        return [Card(rows: [
            toggle("Seite zeigen", "Show the page", "pages.devices", false),
            toggle("Akkus in der Leiste", "Batteries in the bar", "devices.in_bar", false),
            toggle("Melden, wenn ein Akku fast leer ist", "Warn when a battery is low", "devices.low_alert"),
            numbers("Fast leer ab", "Low below", "devices.low_threshold", 20, [10, 15, 20, 30], "%"),
        ]), Card(rows: charging)]
    }
}

// MARK: Meldungen

extension SettingsView {
    var noticeParts: [Part] {
        [Part(id: "notices", group: t("Meldungen", "Notices"), title: t("Meldungen", "Notices"),
              icon: "bell", keys: ["dnd", "dnd_holds", "notices", "alert_sound", "huds", "moves"], cards: noticeCards)]
    }

    private func noticeCards() -> [Card] {
        let sound: Binding<String> = model.binding("alert_sound", "Notchi")
        let gear: Binding<String> = model.binding("notices.headphones", "All")
        return [
            Card(rows: [
                toggle("Nicht stören", "Do not disturb", "dnd", false,
                       hint: t("Hält zurück, was unten eingeschaltet ist.", "Keeps away what is switched on below.")),
                picker("Töne", "Sounds", sound, [("Notchi", "Notchi"), ("Marimba", "Marimba"), ("Glass", t("Glas", "Glass")),
                                                  ("Soft", t("Sanft", "Soft")), ("Arcade", t("Arcade", "Arcade")), ("Off", t("Keine", "None"))]),
            ]),
            // Mitteilungen anderer Programme gibt es auf dem Mac nicht: ohne ihren Schalter.
            Card(title: t("Solange „Nicht stören“ an ist, bleibt weg", "While Do not disturb is on, keep away"), rows: [
                toggle("KI-Helfer", "AI helpers", "dnd_holds.helpers",
                       hint: t("Ihre Meldungen und die Figur, die mitarbeitet", "Their notices, and the mascot working along")),
                toggle("Figur", "Mascot", "dnd_holds.mascot",
                       hint: t("Ihre Besuche und Nickerchen", "Its visits and its naps")),
                toggle("Mac und Geräte", "Mac and devices", "dnd_holds.pc",
                       hint: t("Akku, Netz und Downloads", "Battery, network and downloads")),
                toggle("Erinnerungen", "Reminders", "dnd_holds.reminders",
                       hint: t("Wasser, Aufgaben, Pomodoro und Pausen; sie kommen danach",
                               "Water, tasks, Pomodoro and breaks; they come out afterwards")),
                toggle("Töne", "Sounds", "dnd_holds.sounds",
                       hint: t("Was durchkommt, bleibt still. Lautstärke, Helligkeit und Tasten zeigen sich immer.",
                               "What does come through stays silent. Volume, brightness and keys always show.")),
            ]),
            Card(title: t("Meldungen", "Notices"), rows: [
                picker("Geräte", "Devices", gear, [("All", t("Alle", "All")), ("Audio", t("Nur Audio", "Audio only")),
                                                   ("Off", t("Aus", "Off"))],
                       hint: t("Wenn sich eins verbindet, mit Akkustand", "When one connects, with its battery")),
                toggle("Netzteil und Akku", "Charger and battery", "notices.charger"),
                toggle("Internet weg und wieder da", "Internet lost and back", "notices.network"),
            ]),
            Card(title: t("Anzeigen", "Overlays"), rows: [
                toggle("Lautstärke", "Volume", "huds.volume"),
                toggle("Helligkeit", "Brightness", "huds.brightness",
                       hint: t("macOS meldet sie nur für eingebaute und Apple-Bildschirme.",
                               "macOS reports it only for built-in and Apple displays.")),
                toggle("Feststelltaste", "Caps Lock", "huds.caps_lock",
                       hint: t("Braucht die Bedienungshilfen.", "Needs accessibility access.")),
                toggle("Tastatursprache", "Keyboard language", "huds.language"),
            ]),
            Card(title: t("Bewegen", "Moving"), rows: [
                toggle("An Bewegung erinnern", "Remind me to move", "moves.on", false,
                       hint: t("Nach langem Sitzen am Rechner, nie mitten im Fokus.",
                               "After a long time at the desk, never during focus.")),
                numbers("Nach", "After", "moves.every_min", 60, [20, 30, 45, 60, 90, 120], "min"),
            ]),
        ]
    }
}
