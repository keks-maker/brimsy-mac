import AppKit
import SwiftUI

/// Die Bausteine der Zeilen.
extension SettingsView {
    func t(_ de: String, _ en: String) -> String { model.t(de, en) }

    func toggle(_ de: String, _ en: String, _ path: String, _ fallback: Bool = true, hint: String = "") -> Row {
        Row(t(de, en), hint: hint) {
            Toggle("", isOn: model.binding(path, fallback)).labelsHidden().toggleStyle(.switch)
        }
    }

    func switchRow(_ title: String, hint: String = "", _ isOn: Binding<Bool>) -> Row {
        Row(title, hint: hint) { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch) }
    }

    func picker<V: Hashable>(_ de: String, _ en: String, _ selection: Binding<V>, _ options: [(V, String)], hint: String = "") -> Row {
        Row(t(de, en), hint: hint) {
            Picker("", selection: selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().fixedSize()
        }
    }

    func numbers(_ de: String, _ en: String, _ path: String, _ fallback: Int, _ values: [Int], _ unit: String) -> Row {
        // Ein eigener Wert aus der Datei bleibt wählbar.
        let now = model.value(path, fallback)
        let all = values.contains(now) ? values : (values + [now]).sorted()
        return picker(de, en, model.binding(path, fallback), all.map { ($0, "\($0) \(unit)") })
    }

    func words(_ de: String, _ en: String, _ path: String, _ fallback: String, _ options: [(String, String, String)],
               hint: String = "") -> Row {
        picker(de, en, model.binding(path, fallback), options.map { ($0.0, t($0.1, $0.2)) }, hint: hint)
    }

    func text(_ de: String, _ en: String, _ path: String, placeholder: String = "") -> Row {
        Row(t(de, en)) {
            TextField(placeholder, text: model.binding(path, "")).textFieldStyle(.roundedBorder).frame(width: 180)
        }
    }

    func note(_ de: String, _ en: String) -> Row {
        Row(t(de, en), wide: true) {
            Text(t(de, en)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func tile<V: View>(_ title: String, chosen: Bool, _ pick: @escaping () -> Void, @ViewBuilder _ picture: () -> V) -> some View {
        Button(action: pick) {
            VStack(spacing: 4) {
                picture()
                Text(title).font(.caption)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Verhalten

extension SettingsView {
    var behaviour: [Part] {
        let group = t("Allgemein", "General")
        return [
            Part(id: "behaviour", group: group, title: t("Verhalten", "Behaviour"), icon: "cursorarrow.motionlines",
                 keys: ["hover", "hover_close", "keep_place", "lift_on_hover"], cards: behaviourCards),
            Part(id: "hiding", group: group, title: t("Ausblenden", "Hiding"), icon: "eye.slash",
                 keys: ["hide_fullscreen", "hide_in_capture", "aside"], cards: hidingCards),
            Part(id: "shortcuts", group: group, title: t("Tastenkürzel", "Shortcuts"), icon: "keyboard",
                 keys: ["shortcuts"], cards: shortcutCards),
            Part(id: "display", group: group, title: t("Monitor", "Display"), icon: "display", cards: displayCards),
        ]
    }

    private func behaviourCards() -> [Card] {
        let speeds = [("Instant", "Sofort", "Instantly"), ("Fast", "Schnell", "Fast"), ("Normal", "Normal", "Normal"),
                      ("Slow", "Langsam", "Slow")]
        let language = Binding<String>(
            get: { model.value("language_chosen", false) ? model.value("language", "En") : "" },
            set: { v in
                let patch: [String: Any] = v.isEmpty ? ["language_chosen": false] : ["language_chosen": true, "language": v]
                model.send(["cmd": "set", "settings": patch])
            })
        return [
            Card(rows: [
                words("Öffnen unter dem Zeiger", "Open on hover", "hover", "Normal",
                      speeds + [("ClickOnly", "Nur per Klick", "Only on click")]),
                words("Schließen, wenn der Zeiger geht", "Close when the pointer leaves", "hover_close", "Normal", speeds),
                words("Stelle merken", "Remember your place", "keep_place", "Normal",
                      [("Off", "Aus", "Off"), ("Short", "5 s", "5 s"), ("Normal", "10 s", "10 s"), ("Long", "30 s", "30 s")],
                      hint: t("Wer rechtzeitig zurückkommt, macht dort weiter",
                              "Come back in time and pick up where you left off")),
                toggle("Unter dem Zeiger leicht anheben", "Lift slightly on hover", "lift_on_hover"),
            ]),
            Card(rows: [
                switchRow(t("Bei der Anmeldung starten", "Start at login"), model.login),
                picker("Sprache", "Language", language, [("", t("Wie der Mac", "Like the Mac")), ("De", "Deutsch"), ("En", "English"),
                                                         ("Es", "Español"), ("Nl", "Nederlands"), ("Fr", "Français")],
                       hint: t("Español, Nederlands und Français gelten für die Leiste; dieses Fenster ist dann englisch.",
                               "Español, Nederlands and Français apply to the bar; this window is then in English.")),
            ]),
        ]
    }

    private func hidingCards() -> [Card] {
        let triggers = [("Off", "Aus", "Off"), ("Shift", "Umschalttaste", "Shift"), ("Ctrl", "Control", "Control"),
                        ("Alt", "Wahltaste", "Option"), ("Back", "Seitentaste hinten", "Back button"),
                        ("Forward", "Seitentaste vorn", "Forward button")]
        return [
            Card(rows: [
                toggle("Bei Vollbild ausblenden", "Hide in full screen", "hide_fullscreen"),
                toggle("Nicht in Aufnahmen zeigen", "Keep out of captures", "hide_in_capture", false,
                       hint: t("Für Bildschirmfotos und Präsentationen. Manche Aufnahmeprogramme zeigen sie trotzdem.",
                               "For screenshots and presentations. Some recording apps still show it.")),
            ]),
            Card(title: t("Ausweichen", "Step aside"), rows: [
                words("Solange gedrückt", "While held", "aside.first", "Shift", triggers,
                      hint: t("Nahe der Notch: sie macht Platz und kommt wieder.", "Near the notch: it makes room and comes back.")),
                words("Oder", "Or", "aside.second", "Forward", triggers),
                words("Wegsperren und lösen", "Lock away and release", "aside.lock", "Back",
                      [("Off", "Aus", "Off"), ("Back", "Seitentaste hinten", "Back button"), ("Forward", "Seitentaste vorn", "Forward button")]),
                words("Abstand", "Reach", "aside.reach", "Normal",
                      [("Touch", "Nur bei Berührung", "Only on touch"), ("Close", "Nah", "Close"), ("Normal", "Normal", "Normal"),
                       ("Far", "Weit", "Far")]),
            ]),
        ]
    }

    static let pageKeys = ["music", "pomodoro", "water", "shelf", "todo", "devices", "clipboard", "agents"]

    func pageName(_ key: String) -> String {
        let names = ["music": ("Musik und Video", "Music & video"), "pomodoro": ("Pomodoro", "Pomodoro"), "water": ("Wasser", "Water"),
                     "shelf": ("Ablage", "Shelf"), "todo": ("Aufgaben und Planer", "Tasks and planner"),
                     "devices": ("Geräteakkus", "Device batteries"), "clipboard": ("Zwischenablage", "Clipboard"),
                     "agents": ("Agenten", "Agents")]
        return names[key].map { t($0.0, $0.1) } ?? key
    }

    private func shortcutCards() -> [Card] {
        let row = { (action: String, title: String) -> Row in
            Row(title, hint: model.bar.hotkeys.taken.contains(action)
                ? t("Von einem anderen Programm belegt", "Taken by another app") : "") {
                shortcutField(action)
            }
        }
        var cards = [
            Card(rows: [note("Ab Werk ist nichts belegt. Ein Kürzel braucht zwei Sondertasten oder eine F-Taste.",
                             "Nothing is assigned out of the box. A shortcut needs two modifiers or a function key.")]),
            Card(title: "Notch", rows: [row("open", t("Öffnen und schließen", "Open and close")), row("close", t("Schließen", "Close")),
                                        row("settings", t("Einstellungen", "Settings")),
                                        row("aside", t("Wegsperren und lösen", "Lock away and release")),
                                        row("minimal", t("Als dünne Linie", "As a thin line"))]),
            Card(title: t("Seiten", "Pages"), rows: Self.pageKeys.map { row("page." + $0, pageName($0)) }
                 + [row("planner", t("Kalender", "Calendar"))]),
            Card(title: t("Aktionen", "Actions"), rows: [row("new_task", t("Neue Aufgabe", "New task")),
                                                         row("timer", t("Timer starten oder anhalten", "Start or pause the timer")),
                                                         row("drink", t("Ein Glas eintragen", "Log a drink")),
                                                         row("dnd", t("Nicht stören", "Do not disturb"))]),
        ]
        if model.refused {
            cards.insert(Card(rows: [note("Diese Tasten gehen nicht: zwei Sondertasten (⌃⌥⇧⌘) oder eine F-Taste.",
                                          "Those keys won't do: two modifiers (⌃⌥⇧⌘) or a function key.")]), at: 1)
        }
        return cards
    }

    private func shortcutField(_ action: String) -> some View {
        let keys = model.shortcuts[action]
        return HStack(spacing: 6) {
            Button(model.recording == action ? t("Tasten drücken …", "Press keys…")
                   : keys.map(KeyChord.symbols) ?? t("Aufnehmen", "Record")) {
                if model.recording == action { model.stopRecording() } else { model.record(action) }
            }
            .frame(minWidth: 130, alignment: .trailing)
            Button { model.send(["cmd": "shortcut", "action": action, "keys": NSNull()]) } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .opacity(keys == nil ? 0 : 1).disabled(keys == nil)
        }
    }

    private func displayCards() -> [Card] {
        var screens = [("primary", t("Hauptmonitor", "Main display"))]
        screens += NSScreen.screens.map { ($0.uuid, "\($0.localizedName) (\(Int($0.frame.width))×\(Int($0.frame.height)))") }
        return [
            Card(rows: [
                picker("Monitor", "Display", model.monitor, screens,
                       hint: t("Die Notch sitzt immer mittig oben auf diesem Monitor. Fehlt er, auf dem Hauptmonitor.",
                               "The notch always sits top centre on this display, or on the main display while it is missing.")),
            ]),
            Card(title: t("Menüleiste", "Menu bar"), rows: [
                Row(t("Bedienungshilfen", "Accessibility"),
                    hint: t("Damit bleibt die Notch zugeklappt so schmal, dass sie keine Einträge verdeckt. Ohne sie höchstens 250 Punkte.",
                            "With it the closed notch stays narrow enough to cover no menu bar items. Without it, at most 250 points.")) {
                    if model.trusted {
                        Text(t("Erlaubt", "Allowed")).foregroundStyle(.secondary)
                    } else {
                        Button(t("Erlauben …", "Allow…")) { MenuBarWatch.askForTrust() }
                    }
                },
            ]),
        ]
    }
}

// MARK: Aussehen

extension SettingsView {
    var appearance: [Part] {
        let group = t("Aussehen", "Appearance")
        return [
            Part(id: "look", group: group, title: t("Stil", "Style"), icon: "paintpalette",
                 keys: ["style", "frost_glass", "liquid_glass", "classic_look", "smoke_look", "light_look", "follow_rusty_alone"],
                 cards: lookCards),
            Part(id: "size", group: group, title: t("Größe und Inhalt", "Size and content"), icon: "arrow.up.left.and.arrow.down.right",
                 keys: ["scale", "notch_width", "minimal", "closed_battery", "battery_style"], cards: sizeCards),
            Part(id: "clock", group: group, title: t("Datum und Uhrzeit", "Date and time"), icon: "clock",
                 keys: ["clock_date", "time_format", "date_format"], cards: clockCards),
            Part(id: "mascot", group: group, title: t("Figur", "Mascot"), icon: "face.smiling",
                 keys: ["mascot", "mascot_after_s", "mascot_kind", "mascot_tint", "mascot_name", "agent_mascots",
                        "mascot_mood", "mascot_own"], cards: mascotCards),
        ]
    }

    private func swatch(_ ground: Color, _ ink: Color) -> some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12)
            .fill(ground)
            .overlay(Text("12:45").font(.caption.weight(.semibold)).foregroundStyle(ink))
            .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12).stroke(Color.gray.opacity(0.4)))
            .frame(width: 84, height: 40)
    }

    /// Die Notch in einem Look, von der Brücke gezeichnet.
    private func sample(_ what: String) -> some View {
        MascotImage(engine: model.bar.engine, kind: "look:" + what, tint: model.lookStamp, size: CGSize(width: 84, height: 40))
    }

    private func lookCards() -> [Card] {
        let follow = model.value("follow_rusty_alone", false)
        let style = model.value("style", "Classic")
        let styles = [("Classic", t("Klassisch", "Classic")), ("Smoke", t("Rauch", "Smoke")),
                      ("Frost", t("Milchglas", "Frosted")), ("Liquid", "Liquid Glass"), ("Light", t("Hell", "Light"))]
        var cards = [Card(rows: [
            Row(t("Stil Klassisch Rauch Milchglas Liquid Glass Hell Rusty Files", "Style Classic Smoke Frosted Liquid Glass Light Rusty Files"),
                wide: true) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 5), alignment: .leading, spacing: 8) {
                    ForEach(styles, id: \.0) { s in
                        tile(s.1, chosen: !follow && style == s.0) {
                            model.send(["cmd": "set", "settings": ["style": s.0, "follow_rusty_alone": false]])
                        } _: { sample(s.0) }
                    }
                    tile("Rusty Files", chosen: follow) {
                        model.send(["cmd": "set", "settings": ["follow_rusty_alone": true]])
                    } _: {
                        swatch(Color.orange.opacity(0.35), .primary)
                    }
                    .disabled(RustyFiles.appURL == nil && !follow)
                }
            },
        ])]
        if follow {
            cards.append(Card(rows: [note("Thema, Material, Deckung, Akzent, Schrift und Textgröße kommen live aus Rusty Files.",
                                          "Theme, material, surface, accent, font and text size follow Rusty Files live.")]))
            return cards
        }
        cards.append(presetCard(style))
        if style == "Frost" || style == "Liquid" {
            let key = style == "Frost" ? "frost_glass" : "liquid_glass"
            cards.append(Card(rows: [
                words("Hell oder dunkel", "Light or dark", key + ".mode", "Auto",
                      [("Auto", "Wie der Mac", "Like the Mac"), ("Light", "Hell", "Light"), ("Dark", "Dunkel", "Dark")]),
            ]))
        }
        cards.append(advancedCard())
        return cards
    }

    private func presetCard(_ style: String) -> Card {
        let names = model.looks["names"] as? [String] ?? []
        let presets = model.looks["presets"] as? Int ?? 0
        let chosen = model.looks["chosen"] as? Int ?? 0
        let title = t("Kombination", "Preset")
        return Card(title: title, rows: [
            Row(title + " " + names.joined(separator: " "), wide: true) {
                HStack(spacing: 4) {
                    ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                        tile(name, chosen: chosen == i) {
                            model.send(["cmd": "style_look", "index": i < presets ? i as Any : NSNull()])
                        } _: { sample(style + ":" + (i < presets ? String(i) : "own")) }
                    }
                }
            },
        ])
    }

    /// Die Regler, zugeklappt; die Suche findet sie trotzdem.
    private func advancedCard() -> Card {
        let title = t("Erweitert", "Advanced")
        var rows = [Row(title, hint: t("Jedes Detail selbst einstellen", "Fine-tune every detail yourself")) {
            Toggle("", isOn: Binding(get: { model.advanced }, set: { model.advanced = $0 })).labelsHidden().toggleStyle(.switch)
        }]
        if model.advanced || !query.isEmpty {
            rows += (model.looks["knobs"] as? [[String: Any]] ?? []).map(knobRow)
        }
        return Card(rows: rows)
    }

    private func knobRow(_ knob: [String: Any]) -> Row {
        let number = { (k: String) in (knob[k] as? NSNumber)?.doubleValue ?? 0 }
        let (min, max, step) = (number("min"), number("max"), number("step"))
        let path = knob["key"] as? String ?? ""
        let stored: Binding<Double> = model.binding(path, number("value"))
        let slider = Binding<Double>(get: { number("value") }, set: { v in
            let next = (min + ((v - min) / step).rounded() * step) * 1000
            stored.wrappedValue = next.rounded() / 1000
        })
        return Row(knob["title"] as? String ?? "", hint: knob["help"] as? String ?? "") {
            HStack {
                Slider(value: slider, in: min...Swift.max(max, min + 0.001)).frame(width: 180)
                Text("\(Int(number("percent"))) %").monospacedDigit().frame(width: 48, alignment: .trailing)
            }
        }
    }

    private func sizeCards() -> [Card] {
        let scale: Double = model.value("scale", 1.0)
        let battery = model.value("battery_style", "Block")
        let batteries = [("Block", t("Block", "Block")), ("Ring", t("Ring", "Ring")), ("Symbol", t("Symbol", "Symbol")),
                         ("Level", t("Mit Prozent", "With percent"))]
        return [
            Card(rows: [
                Row(t("Größe", "Size"), hint: "80–160 %") {
                    HStack {
                        Slider(value: Binding(get: { scale }, set: { model.binding("scale", 1.0).wrappedValue = ($0 * 20).rounded() / 20 }),
                               in: 0.8...1.6).frame(width: 200)
                        Text("\(Int((scale * 100).rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                },
                words("Breite geöffnet", "Width when open", "notch_width", "Normal",
                      [("Normal", "Normal", "Normal"), ("Wide", "Breit", "Wide"), ("ExtraWide", "Sehr breit", "Extra wide")]),
                toggle("Zugeklappt nur als dünne Linie", "Closed as a thin line only", "minimal", false),
            ]),
            Card(title: t("Akku", "Battery"), rows: [
                Row(t("Akkusymbol", "Battery symbol"), wide: true) {
                    HStack(spacing: 8) {
                        ForEach(batteries, id: \.0) { b in
                            tile(b.1, chosen: battery == b.0) { model.binding("battery_style", "Block").wrappedValue = b.0 } _: {
                                MascotImage(engine: model.bar.engine, kind: "battery:" + b.0, tint: "Own",
                                            size: CGSize(width: 56, height: 30))
                            }
                        }
                    }
                },
                words("Zugeklappt zeigen", "Show when closed", "closed_battery", "Always",
                      [("Always", "Immer", "Always"), ("Low", "Nur wenn er knapp ist", "Only when low"), ("Never", "Nie", "Never")]),
            ]),
        ]
    }

    private func clockCards() -> [Card] {
        [Card(rows: [
            words("Zeitformat", "Time format", "time_format", "System",
                  [("System", "Wie der Mac", "Like the Mac"), ("H24", "24 Stunden", "24-hour"), ("H12", "12 Stunden", "12-hour")]),
            toggle("Datum neben der Uhrzeit", "Date next to the time", "clock_date", false),
            words("Datumsformat", "Date format", "date_format", "Full",
                  [("Full", "Ausführlich", "Full"), ("Short", "Kurz", "Short"), ("DayMonth", "Tag und Monat", "Day and month"),
                   ("Numeric", "Zahlen", "Numbers")]),
        ])]
    }

    /// Ein ganzer Charakter oder, was davon einzeln gewählt ist ("Character").
    private func visitCards() -> [Card] {
        let antics = model.state["antics"] as? [String: Any] ?? [:]
        let count = model.state["antics_count"] as? [Int] ?? [0, 0]
        let own = model.state["antics_own"] as? Bool ?? false
        let open = model.showsAntics || !query.isEmpty
        let mood = Binding<String>(get: { own ? "Own" : model.value("mascot_mood", "Quiet") },
                                   set: { if $0 != "Own" { model.send(["cmd": "mood", "mood": $0]) } })
        let title = t("Charakter", "Character")
        let sub = count.first == 0
            ? t("Nur bei Abwesenheit", "Only appears when you're away")
            : t("Macht \(count.first ?? 0) von \(count.last ?? 0) Dingen; zum Wählen klicken",
                "Does \(count.first ?? 0) of \(count.last ?? 0) things; click to choose")
        let moods = [("Quiet", t("Ruhig", "Quiet")), ("Normal", "Normal"), ("Playful", t("Verspielt", "Playful"))]
            + (own ? [("Own", t("Benutzerdefiniert", "Custom"))] : [])
        // Vier Stufen passen nicht neben die Beschriftung: die Wahl steht darunter.
        let head = Row(title, hint: sub, keywords: moods.map(\.1).joined(separator: " "), wide: true) {
            VStack(alignment: .leading, spacing: 8) {
                Button { model.showsAntics.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                            Text(sub).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Picker("", selection: mood) {
                    ForEach(moods, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.leading, 16)
            }
        }
        var cards = [Card(title: t("Besuche", "Visits"), rows: [head])]
        guard open else { return cards }
        let does = { (key: String, title: String, hint: String) in
            switchRow(title, hint: hint, Binding(get: { antics[key] as? Bool ?? false },
                                                 set: { model.send(["cmd": "antic", "key": key, "on": $0]) }))
        }
        cards.append(Card(title: t("Während du den Mac nutzt", "While you use your Mac"), rows: [
            does("celebrates", t("Trinkt und feiert mit", "Drinks and celebrates with you"),
                 t("Wasser, Pausen, die letzte Aufgabe des Tages, ein fertiger KI-Helfer",
                   "Water, breaks, the last task of the day, an AI helper that is done")),
            does("worries", t("Sorgt sich um den Akku", "Worries about the battery"),
                 t("Mac und Geräte, und ist erleichtert am Ladegerät",
                   "Your Mac's and your devices', and is relieved once you plug in")),
            does("notices", t("Spielt in den Meldungen mit", "Acts in the notices"),
                 t("Frisst Downloads, zieht den Stecker, trägt Kopfhörer, will Wasser",
                   "Eats downloads, unplugs, puts on headphones, asks for water")),
            does("lingers", t("Bleibt, wenn du zurückkommst", "Stays when you come back"),
                 t("Schaut dem Mauszeiger zu und gähnt nach langem Ruhezustand",
                   "Watches the pointer, and yawns after your Mac slept long")),
            does("petted", t("Lässt sich streicheln", "Likes to be petted"),
                 t("Ein Klick und sie lächelt; zu viele machen sie schwindlig",
                   "A click makes it smile; too many make it dizzy")),
            does("music", t("Wiegt sich zur Musik", "Sways to your music"),
                 t("Wenn ein Titel beginnt, höchstens alle zehn Minuten",
                   "When a song starts, once every ten minutes at most")),
            does("keys", t("Reagiert auf Feststelltaste, Helligkeit und Ton",
                           "Reacts to Caps Lock, brightness and volume"),
                 t("Ruft, trägt Sonnenbrille, und lauter Ton bläst sie um",
                   "It shouts, wears sunglasses, and loud sound blows it back")),
            does("calls", t("Bemerkt Kamera und Mikrofon", "Notices the camera and microphone"),
                 t("Ein Zwinkern, wenn ein Programm sie nutzt",
                   "A wink when a program starts using them")),
            note("Unabhängig davon kommt sie, wenn du weg bist, und arbeitet mit deinen KI-Helfern mit, die eigene Einstellungen haben.",
                 "Whatever you choose here, it still comes out when you're away and works along with your AI helpers, which have their own settings."),
        ]))
        return cards
    }

    private func mascotCards() -> [Card] {
        if let id = mascotFor, let h = model.helpers.first(where: { $0["id"] as? String == id }) {
            return helperMascotCards(id, h)
        }
        let kind: Binding<String> = model.binding("mascot_kind", "Bolitas")
        let tint: Binding<String> = model.binding("mascot_tint", "Own")
        let own = [
            Card(rows: [
                toggle("Figur zeigen", "Show the mascot", "mascot"),
                Row(t("Figur", "Mascot") + " " + mascotKinds.map(\.1).joined(separator: " "), wide: true) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        ForEach(mascotKinds, id: \.0) { k in
                            tile(k.1, chosen: kind.wrappedValue == k.0) { kind.wrappedValue = k.0 } _: {
                                MascotImage(engine: model.bar.engine, kind: k.0, tint: tint.wrappedValue)
                                    .frame(width: 110, height: 30).clipped()
                            }
                        }
                    }
                },
                picker("Farbe", "Color", tint, mascotTints.map { ($0.0, t($0.1, $0.2)) }),
                text("Name", "Name", "mascot_name"),
                numbers("Ruht nach", "Rests after", "mascot_after_s", 90, [30, 90, 300], "s"),
            ]),
        ]
        return own + (model.value("mascot", true) ? visitCards() : [])
    }

    /// "Anpassen" unter Verbindungen, auch aus einem Treffer der Suche.
    func openHelperMascot(_ id: String) {
        query = ""
        mascotFor = id
        selected = "mascot"
    }

    func closeHelperMascot() {
        query = ""
        mascotFor = nil
        selected = "links"
    }

    /// Die Figur eines Helfers ("Its mascot" unter Verbindungen).
    private func helperMascotCards(_ id: String, _ h: [String: Any]) -> [Card] {
        let mascot = h["mascot"] as? [String: Any]
        let own = mascot?["on"] as? Bool ?? false
        let set = { (on: Bool, key: String?, value: String) in
            var c: [String: Any] = ["cmd": "agent_mascot", "helper": id, "on": on]
            if let key { c[key] = value }
            model.send(c)
        }
        var rows = [switchRow(t("Eigene Figur", "Own mascot"),
                              Binding(get: { own }, set: { set($0, nil, "") }))]
        if own {
            let kind = mascot?["kind"] as? String ?? "Bolitas"
            let tint = Binding(get: { mascot?["tint"] as? String ?? "Own" }, set: { set(true, "tint", $0) })
            rows.append(Row(t("Figur", "Mascot"), wide: true) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(mascotKinds, id: \.0) { k in
                        tile(k.1, chosen: kind == k.0) { set(true, "kind", k.0) } _: {
                            MascotImage(engine: model.bar.engine, kind: k.0, tint: tint.wrappedValue)
                                .frame(width: 110, height: 30).clipped()
                        }
                    }
                }
            })
            rows.append(picker("Farbe", "Color", tint, mascotTints.map { ($0.0, t($0.1, $0.2)) }))
            rows.append(Row(t("Name", "Name")) {
                TextField("", text: Binding(get: { mascot?["name"] as? String ?? "" }, set: { set(true, "name", $0) }))
                    .textFieldStyle(.roundedBorder).frame(width: 180)
            })
        }
        let back = Row(t("Zurück zu den Verbindungen", "Back to Connections")) {
            Button(t("Zurück", "Back")) {
                closeHelperMascot()
            }
        }
        return [Card(title: h["name"] as? String ?? id, rows: rows), Card(rows: [back])]
    }
}
