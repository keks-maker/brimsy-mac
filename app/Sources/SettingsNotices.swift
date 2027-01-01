import AppKit
import SwiftUI

// MARK: Hinweise und HUD (wie `sections.rs` der Vorlage)

extension SettingsView {
    var noticeParts: [Part] {
        [
            Part(id: "notices", title: t("Meldungen", "Notifications"), icon: "bell",
                 keys: ["dnd", "dnd_holds", "note_time", "alert_sound", "moves"],
                 cards: { dndCards() + [timeAndSoundCard(), breakCard()] }),
            Part(id: "mac", title: t("Mac und Geräte", "Mac and devices"), icon: "laptopcomputer",
                 keys: ["notices", "in_use_dot", "huds", "snip_notice"],
                 cards: { [macCard(), hudCard(), snipCard()] }),
        ]
    }

    private func dndCards() -> [Card] {
        [
            Card(title: t("Nicht stören", "Do not disturb"), rows: [
                toggle("Nicht stören", "Do not disturb", "dnd", false,
                       hint: t("Unterdrückt, was unten eingeschaltet ist", "Keeps away what you choose here")),
            ]),
            // Mitteilungen anderer Programme gibt es auf dem Mac nicht: ohne ihren Schalter.
            Card(title: t("Das wird unterdrückt", "While it's on, keep away"), rows: [
                toggle("KI-Helfer", "AI helpers", "dnd_holds.helpers",
                       hint: t("Ihre Meldungen und das Maskottchen, das die Arbeit zeigt", "Their notices, and the mascot working along")),
                toggle("Maskottchen", "Mascot", "dnd_holds.mascot",
                       hint: t("Seine Besuche und Nickerchen", "Its visits and its naps")),
                toggle("Mac und Geräte", "Mac and devices", "dnd_holds.pc",
                       hint: t("Akku, Netzwerk, Downloads und Updates", "Battery, network, downloads and updates")),
                toggle("Erinnerungen", "Reminders", "dnd_holds.reminders",
                       hint: t("Wasser, Aufgaben, Pomodoro und Pausen; sie werden danach nachgeholt",
                               "Water, tasks, Pomodoro and breaks; they come out afterwards")),
                toggle("Töne", "Sounds", "dnd_holds.sounds",
                       hint: t("Was trotzdem erscheint, macht keinen Ton", "What does come through stays silent")),
                note("Anzeigen zu Lautstärke, Helligkeit und Ihren Bildschirmfotos erscheinen immer. „Nicht stören“ lässt sich auch per Tastenkürzel ein- und ausschalten.",
                     "Volume, brightness and your snips always show. You can also switch it with a shortcut."),
            ], formerly: t("Nicht stören", "Do not disturb")),
        ]
    }

    private func timeAndSoundCard() -> Card {
        let time = picker("Anzeigedauer", "How long they stay", model.binding("note_time", "Normal"),
                          [("Brief", t("2,5 s", "2.5 s")), ("Normal", "4 s"), ("Long", "7 s"), ("Longer", "12 s")],
                          hint: t("Gilt für alle Meldungen; unter der Maus bleiben sie stehen",
                                  "Your AI helpers' too; they wait under the pointer"))
        return Card(title: t("Dauer und Ton", "Duration and sound"), rows: [time, soundRow()],
                    formerly: t("Dauer und Bildschirmfotos", "Apps and snips"))
    }

    private func snipCard() -> Card {
        Card(title: t("Bildschirmfotos", "Screenshots"), rows: snipRows(), formerly: t("Dauer und Bildschirmfotos", "Apps and snips"))
    }

    private func snipRows() -> [Row] {
        let hint = t("Vorschau mit Knöpfen zum Bearbeiten und Speichern", "When you snip the screen, with buttons to edit and save it")
        let more = t("Jedes Foto, das macOS als Datei sichert, erscheint als Vorschau mit Knöpfen zum Bearbeiten und Speichern. macOS fragt womöglich nach dem Ordner.",
                     "For every screenshot macOS saves as a file, with buttons to edit and save it. macOS may ask for the folder.")
        var rows = [Row(t("Bildschirmfotos in der Notch zeigen", "A photo of every snip"), hint: hint, more: more) {
            Toggle("", isOn: model.snipPhoto).labelsHidden().toggleStyle(.switch)
        }]
        guard model.bar.prefs.screenshots else { return rows }
        if model.bar.services.screenshots.waiting {
            rows.append(Row(t("Für den neuen Ordner der Bildschirmfotos fehlt noch die Freigabe.",
                              "The new screenshots folder still needs your permission."), mac: true) {
                Button(t("Zugriff erlauben", "Allow access")) { model.bar.services.screenshots.ask() }
            })
        }
        if model.bar.services.screenshots.denied {
            rows.append(permission(t("macOS erlaubt Brimsy den Ordner der Bildschirmfotos nicht.",
                                     "macOS does not allow Brimsy into the screenshots folder."), "FilesAndFolders"))
        }
        if ScreenshotWatch.floatingPreview() {
            rows.append(note("Mit der schwebenden Vorschau sichert macOS das Foto erst, wenn diese verschwunden ist, also einige Sekunden später. Sofort kommt die Meldung, wenn Sie unter ⇧⌘5 bei „Optionen“ „Schwebende Miniatur anzeigen“ abwählen.",
                             "With the floating preview, macOS saves the screenshot only once the preview is gone, a few seconds later. The notice comes at once if you turn off “Show Floating Thumbnail” under ⇧⌘5, “Options”."))
        }
        return rows
    }

    private func macCard() -> Card {
        let gear: Binding<String> = model.binding("notices.headphones", "All")
        return Card(title: t("Meldungen", "Notifications"), rows: [
            toggle("Ladegerät", "Charger", "notices.charger",
                   hint: t("Meldet beim Ein- und Ausstecken", "When you plug it in or unplug it")),
            picker("Geräte", "Devices", gear, [("All", t("Alle", "All")), ("Audio", t("Nur Audio", "Audio only")),
                                               ("Off", t("Aus", "Off"))],
                   hint: t("Meldet, wenn sich eins verbindet, mit Akkustand", "When one connects, with its battery")),
            toggle("Internet", "Internet", "notices.network",
                   hint: t("Meldet, wenn die Verbindung abbricht und zurückkehrt", "When the connection drops and when it is back")),
            toggle("Mikrofon in Benutzung", "Microphone in use", "in_use_dot",
                   hint: t("Ein Punkt an der Notch, solange ein Programm es benutzt; ein Klick schaltet es stumm",
                           "A dot on the notch while a program uses it; a click mutes it")),
        ])
    }

    private var soundNames: [(String, String)] {
        [("Notchi", t("Glocken", "Bells")), ("Marimba", "Marimba"), ("Glass", t("Glas", "Glass")),
         ("Soft", t("Sanft", "Soft")), ("Arcade", t("Arcade", "Arcade")), ("Off", t("Keiner", "None"))]
    }

    private func soundRow() -> Row {
        let chosen: String = model.value("alert_sound", "Notchi")
        let head = t("Ton der Meldungen", "Alert sound")
        let sub = t("Anklicken zum Auswählen, noch einmal klicken: nächste Melodie",
                    "Click one to choose it, and again to hear its other tunes")
        return Row(head, hint: sub, keywords: soundNames.map(\.1).joined(separator: " "), wide: true) {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(head)
                        Text(sub).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 4) {
                        ForEach(soundNames, id: \.0) { s in
                            tile(s.1, chosen: chosen == s.0) { pickSound(s.0, already: chosen == s.0) } _: {
                                Image(systemName: s.0 == "Off" ? "speaker.slash" : "speaker.wave.2")
                                    .font(.title3).frame(width: 56, height: 24)
                            }
                        }
                    }
                }
            }
    }

    /// Ein anderer Klang spielt von selbst; derselbe noch einmal: die nächste Melodie.
    private func pickSound(_ name: String, already: Bool) {
        if !already {
            model.tune = 0
            model.binding("alert_sound", "Notchi").wrappedValue = name
        } else if name != "Off" {
            model.tune += 1
            model.send(["cmd": "tune", "index": model.tune])
        }
    }

    private func hudCard() -> Card {
        Card(title: t("Lautstärke und Tasten", "Volume and keys"), rows: [
            toggle("Lautstärke", "Volume", "huds.volume", hint: t("Zeigt beim Ändern die Stufe in der Notch", "Shows the level in the notch")),
            toggle("Helligkeit", "Brightness", "huds.brightness",
                   hint: t("Zeigt beim Ändern die Stufe in der Notch", "Shows the level in the notch"),
                   more: t("macOS meldet sie nur für eingebaute und Apple-Bildschirme.",
                           "macOS reports it only for built-in and Apple displays.")),
            toggle("Mikrofon", "Microphone", "huds.microphone", hint: t("Zeigt, ob das Mikrofon stumm ist", "Says whether it is muted or not")),
            toggle("Feststelltaste", "Caps Lock", "huds.caps_lock",
                   hint: t("Meldet, ob sie an oder aus ist", "Says whether it is on or off"),
                   more: t("Braucht die Freigabe „Bedienungshilfen“.", "Needs accessibility access.")),
            toggle("Tastatursprache", "Keyboard language", "huds.language",
                   hint: t("Meldet die neue Sprache beim Wechsel", "Says which one you switched to")),
            note("Sind Feststelltaste und Tastatursprache aus, beobachtet Brimsy die Tastatur nicht mehr.",
                 "With Caps Lock and Keyboard language off, Brimsy stops watching the keyboard."),
        ])
    }

    private func breakCard() -> Card {
        var rows = [
            toggle("An Bewegung erinnern", "Remind me to move", "moves.on", false,
                   hint: t("Nach langer Zeit am Mac", "After a long stretch at the Mac"),
                   more: t("Fünf Minuten ohne Maus und Tastatur zählen schon als Pause. Während einer Pomodoro-Arbeitsphase wird gewartet.",
                           "Five minutes away from the mouse and keyboard already count as a break. It waits while a Pomodoro focus is running.")),
        ]
        if model.value("moves.on", false) {
            rows.append(stepper(t("Erinnern nach", "Every"), t("So lange am Mac ohne Pause", "Of using the Mac without a break"),
                                "moves.every_min", 60, 20...120, 5, { "\($0) min" }))
        }
        return Card(title: t("Pausen", "Breaks"), rows: rows)
    }
}
