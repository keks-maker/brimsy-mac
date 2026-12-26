import SwiftUI

/// Die Seiten der Leiste und ihre Schalter.
struct PagesSettings: View {
    @ObservedObject var model: SettingsModel

    private func toggle(_ de: String, _ en: String, _ path: String, _ fallback: Bool = true) -> some View {
        Toggle(model.t(de, en), isOn: model.binding(path, fallback))
    }

    private func number(_ de: String, _ en: String, _ path: String, _ fallback: Int, _ values: [Int], _ unit: String) -> some View {
        Picker(model.t(de, en), selection: model.binding(path, fallback)) {
            ForEach(values, id: \.self) { Text("\($0) \(unit)").tag($0) }
        }
    }

    var body: some View {
        Form {
            Section(model.t("Seiten", "Pages")) {
                toggle("Musik und Video", "Music & video", "pages.music")
                toggle("Pomodoro", "Pomodoro", "pages.pomodoro")
                toggle("Wasser", "Water", "pages.water")
                toggle("Ablage", "Shelf", "pages.shelf")
                toggle("Aufgaben und Planer", "Tasks and planner", "pages.todo")
                toggle("Zwischenablage", "Clipboard", "pages.clipboard")
                toggle("Geräteakkus", "Device batteries", "pages.devices", false)
                toggle("Agenten", "Agents", "pages.agents")
            }
            Section(model.t("Musik", "Music")) {
                toggle("Songtexte von LRCLIB laden", "Fetch lyrics from LRCLIB", "lyrics_online")
                toggle("Equalizer in der Leiste", "Equalizer in the bar", "equalizer")
                Toggle(model.t("Musik und Spotify per Automation steuern (nur falls der Adapter nicht geht)",
                               "Control Music and Spotify with Automation (only if the adapter fails)"),
                       isOn: model.pref(\.musicControl))
            }
            Section("Pomodoro") {
                number("Fokus", "Focus", "pomodoro.focus_min", 25, [15, 20, 25, 30, 45, 50, 60], "min")
                number("Kurze Pause", "Short break", "pomodoro.short_min", 5, [3, 5, 10, 15], "min")
                number("Lange Pause", "Long break", "pomodoro.long_min", 15, [10, 15, 20, 30], "min")
                toggle("Am Ende aufklappen", "Open when it ends", "pomodoro.open_on_end")
                toggle("Ton", "Sound", "pomodoro.sound")
            }
            Section(model.t("Wasser", "Water")) {
                toggle("Erinnern", "Remind me", "water.reminders")
                number("Tagesziel", "Daily goal", "water.goal_ml", 2000, [1500, 2000, 2500, 3000], "ml")
                number("Ein Schluck", "One sip", "water.sip_ml", 250, [150, 200, 250, 330, 500], "ml")
                number("Abstand", "Every", "water.every_min", 60, [30, 45, 60, 90, 120], "min")
                number("Ab", "From", "water.from_hour", 9, Array(6...12), model.t("Uhr", "h"))
                number("Bis", "Until", "water.to_hour", 20, Array(16...23), model.t("Uhr", "h"))
            }
            Section(model.t("Aufgaben und Kalender", "Tasks and calendar")) {
                toggle("Bei fälligen Aufgaben melden", "Notify when a task is due", "todo.alerts")
                Toggle(model.t("Termine aus dem Kalender zeigen", "Show calendar events"),
                       isOn: model.pref(\.calendar) { [weak model] apply in
                           model?.bar.services.calendar.requestAccess(apply)
                       })
                Text(model.t("Der Kalender öffnet sich mit einem Klick auf Datum und Uhrzeit in der offenen Leiste.",
                             "The calendar opens with a click on date and time in the open bar."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(model.t("Zwischenablage", "Clipboard")) {
                Toggle(model.t("Kopien mitlesen (macOS fragt womöglich nach)", "Read what you copy (macOS may ask)"),
                       isOn: model.pref(\.clipboard))
                toggle("Bilder aufnehmen", "Keep images", "clip_images")
                toggle("Verlauf auf der Platte speichern", "Save the history on disk", "keep_clipboard", false)
                Text(model.t("Als vertraulich oder flüchtig markierte Kopien werden nie aufgenommen.",
                             "Copies marked as confidential or transient are never recorded."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct NoticesSettings: View {
    @ObservedObject var model: SettingsModel

    private func toggle(_ de: String, _ en: String, _ path: String) -> some View {
        Toggle(model.t(de, en), isOn: model.binding(path, true))
    }

    var body: some View {
        Form {
            Section(model.t("Meldungen", "Notices")) {
                toggle("Kopfhörer verbunden", "Headphones connected", "notices.headphones")
                toggle("Netzteil und Akku", "Charger and battery", "notices.charger")
                toggle("Internet weg und wieder da", "Internet lost and back", "notices.network")
                toggle("Fällige Aufgabe", "Task due", "todo.alerts")
                toggle("Geräteakku fast leer", "Device battery low", "devices.low_alert")
            }
            Section(model.t("Anzeigen", "Overlays")) {
                toggle("Lautstärke", "Volume", "huds.volume")
                toggle("Helligkeit", "Brightness", "huds.brightness")
                toggle("Feststelltaste", "Caps Lock", "huds.caps_lock")
                Text(model.t("Helligkeit meldet macOS nur für eingebaute und Apple-Bildschirme; die Feststelltaste braucht die Bedienungshilfen.",
                             "macOS reports brightness only for built-in and Apple displays; Caps Lock needs accessibility access."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
