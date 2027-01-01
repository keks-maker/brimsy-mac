import SwiftUI

// MARK: Kalender (`sections/calendar.rs` der Vorlage)

extension SettingsView {
    var calendarPart: Part {
        Part(id: "calendar", title: t("Kalender", "Calendar"), icon: "calendar",
             keys: ["appointment_notice"], parent: "pages", cards: calendarCards)
    }

    private func calendarCards() -> [Card] {
        var mac = [switchRow(t("Termine aus dem Kalender zeigen", "Show calendar events"),
                             hint: t("Ein Klick auf Datum und Uhrzeit oben in der offenen Notch öffnet den Kalender.",
                                     "The calendar opens with a click on date and time in the open bar."),
                             mac: true, model.calendar)]
        if model.calendarDenied {
            mac.append(permission(t("macOS erlaubt Brimsy den Kalender nicht.", "macOS does not allow Brimsy to read the calendar."),
                                  "Calendars"))
        }
        let list = model.state["calendars"] as? [[String: Any]] ?? []
        var own = list.map { calendarRow($0) }
        if let locked = model.state["calendars_locked"] as? [String: Any] {
            var text = locked["why"] as? String == "refused" ? CalendarAddRow.refused(model)
                : model.t("Brimsy wartet auf Ihre Bestätigung im Schlüsselbund-Dialog.",
                          "Brimsy is waiting for you to confirm the Keychain dialog.")
            if locked["kept"] as? Bool == true {
                text += " " + model.t("Ihre Kalender-Adressen bleiben unverändert.", "Your calendar addresses stay as they are.")
            }
            own.append(Row(text, keywords: "iCal webcal", wide: true) {
                Text(text).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            })
        } else if list.count < 5 {
            own.append(Row(t("Kalender hinzufügen", "Add a calendar"), keywords: "iCal webcal", wide: true) {
                CalendarAddRow(model: model)
            })
        }
        let help = [
            t("Google Kalender: im Web unter Einstellungen den Kalender wählen, „Kalender integrieren“, und die geheime Adresse im iCal-Format kopieren.",
              "Google Calendar: on the web, open Settings, pick the calendar, go to Integrate calendar and copy the secret address in iCal format."),
            t("Outlook: im Web unter Einstellungen, Kalender, Freigegebene Kalender, „Kalender veröffentlichen“, und den ICS-Link kopieren.",
              "Outlook: on the web, open Settings, Calendar, Shared calendars, Publish a calendar, and copy the ICS link."),
            t("iCloud: den Kalender öffentlich freigeben und den Link kopieren.",
              "iCloud: share the calendar as a public calendar and copy its link."),
            t("Wer diese Adresse kennt, kann den Kalender lesen: geben Sie sie nicht weiter.",
              "Anyone with that address can read the calendar, so keep it to yourself."),
        ].joined(separator: "\n")
        own.append(Row(t("So finden Sie die Adresse", "Where to find the address"), keywords: help, wide: true) {
            Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        })
        let notice = picker("Vor Terminen erinnern", "Before an appointment", model.binding("appointment_notice", 0),
                            [0, 5, 10, 15, 30].map { ($0, $0 == 0 ? t("Aus", "Off") : "\($0) min") },
                            hint: t("Eine Meldung mit Uhrzeit und Ort", "A notice with the time and place"))
        return [Card(title: t("Kalender von macOS", "macOS calendars"), rows: mac),
                Card(title: t("Kalender per iCal-Adresse", "Calendars by iCal address"), rows: own),
                Card(rows: [notice])]
    }

    private func calendarRow(_ c: [String: Any]) -> Row {
        let id = c["id"] as? String ?? ""
        let hint: String = switch c["state"] as? String {
        case "fine": t("Wird alle halbe Stunde erneuert", "Renewed every half hour")
        case "failed_copy": t("Ließ sich nicht lesen; die letzte Kopie wird gezeigt", "Could not be read; showing the last copy")
        case "failed": t("Ließ sich nicht lesen. Ist es die iCal-Adresse?", "Could not be read. Is this its iCal address?")
        default: t("Wird gelesen …", "Reading…")
        }
        return Row(c["name"] as? String ?? "", hint: hint) {
            Button(t("Entfernen", "Remove")) { model.send(["cmd": "calendar_remove", "id": id]) }
        }
    }
}

/// Das Feld für eine neue Adresse. Sie bleibt nur, solange sie getippt wird.
private struct CalendarAddRow: View {
    let model: SettingsModel
    @State private var address = ""
    @State private var answer: Int32 = 0
    static func refused(_ model: SettingsModel) -> String {
        model.t("Der Zugriff auf den Schlüsselbund wurde abgelehnt. Nach einem Neustart von Brimsy können Sie es erneut versuchen. Eine gerade eingetragene Adresse müssen Sie dann neu eingeben.",
                "Access to the Keychain was denied. Restart Brimsy to try again. An address you just entered has to be typed again.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.t("Kalender hinzufügen", "Add a calendar"))
            HStack {
                TextField("https://…", text: $address).textFieldStyle(.roundedBorder).labelsHidden()
                    .onChange(of: address) { answer = 0 }
                    .onSubmit(add)
                Button(model.t("Hinzufügen", "Add"), action: add)
            }
            Text(hint).font(.caption).foregroundStyle(answer == 0 ? Color.secondary : Color.red)
        }
        .onDisappear { address = "" }
    }

    private var hint: String {
        switch answer {
        case 1: model.t("Das ist keine iCal-Adresse", "That is not an iCal address")
        case 2: model.t("Nur https- oder webcal-Adressen", "Only https or webcal addresses")
        case 3: model.t("Diesen Kalender gibt es schon", "That calendar is already here")
        case 5: Self.refused(model)
        default: model.t("iCal-Adresse, verschlüsselt gespeichert", "iCal address, stored encrypted")
        }
    }

    private func add() {
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        answer = model.addCalendar(address)
        if answer == 0 { address = "" }
    }
}
