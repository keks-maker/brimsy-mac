import AppKit
import SwiftUI

/// Die Bausteine der Zeilen.
extension SettingsView {
    func t(_ de: String, _ en: String) -> String { model.t(de, en) }

    func toggle(_ de: String, _ en: String, _ path: String, _ fallback: Bool = true, hint: String = "", more: String = "",
                enabled: Bool = true) -> Row {
        var row = Row(t(de, en), hint: hint, more: more) {
            Toggle("", isOn: model.binding(path, fallback)).labelsHidden().toggleStyle(.switch).disabled(!enabled)
        }
        row.off = !enabled
        row.stamp = [path, model.value(path, fallback), enabled]
        return row
    }

    func switchRow(_ title: String, hint: String = "", more: String = "", mac: Bool = false, enabled: Bool = true,
                   _ isOn: Binding<Bool>) -> Row {
        var row = Row(title, hint: hint, more: more, mac: mac) {
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).disabled(!enabled)
        }
        row.off = !enabled
        row.stamp = [isOn.wrappedValue, enabled]
        return row
    }

    /// − Wert + wie die Zähler des Originals; ein fremder Wert aus der Datei bleibt, bis man drückt.
    func stepper(_ title: String, _ hint: String, _ path: String, _ fallback: Int, _ range: ClosedRange<Int>, _ step: Int,
                 _ label: (Int) -> String, enabled: Bool = true) -> Row {
        let now = model.value(path, fallback)
        let shown = label(now)
        let set = { (v: Int) in model.binding(path, fallback).wrappedValue = v }
        var row = Row(title, hint: hint) {
            HStack(spacing: 6) {
                Button { set(Self.stepped(now, up: false, range, step)) } label: { Image(systemName: "minus").frame(width: 12, height: 14) }
                    .disabled(now <= range.lowerBound)
                Text(shown).monospacedDigit().frame(minWidth: 62)
                Button { set(Self.stepped(now, up: true, range, step)) } label: { Image(systemName: "plus").frame(width: 12, height: 14) }
                    .disabled(now >= range.upperBound)
            }
            .disabled(!enabled)
            .fixedSize()
        }
        row.off = !enabled
        return row
    }

    static func stepped(_ value: Int, up: Bool, _ range: ClosedRange<Int>, _ step: Int) -> Int {
        Int(brimsy_step_value(UInt32(max(value, 0)), up, UInt32(range.lowerBound), UInt32(range.upperBound), UInt32(step)))
    }

    func picker<V: Hashable>(_ de: String, _ en: String, _ selection: Binding<V>, _ options: [(V, String)], hint: String = "",
                             more: String = "") -> Row {
        var row = Row(t(de, en), hint: hint, more: more) {
            Picker("", selection: selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().fixedSize()
        }
        row.stamp = [selection.wrappedValue] + options.map { AnyHashable($0.1) }
        return row
    }

    func words(_ de: String, _ en: String, _ path: String, _ fallback: String, _ options: [(String, String, String)],
               hint: String = "", more: String = "") -> Row {
        picker(de, en, model.binding(path, fallback), options.map { ($0.0, t($0.1, $0.2)) }, hint: hint, more: more)
    }

    func text(_ de: String, _ en: String, _ path: String, placeholder: String = "") -> Row {
        Row(t(de, en)) {
            TextField(placeholder, text: model.binding(path, "")).textFieldStyle(.roundedBorder).frame(width: 180)
        }
    }

    func note(_ de: String, _ en: String) -> Row { info(t(de, en)) }

    /// Eine graue Notiz, schon übersetzt.
    func info(_ text: String) -> Row {
        Row(text, wide: true) {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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

// MARK: Allgemein

extension SettingsView {
    var shortcutsPart: Part {
        Part(id: "shortcuts", title: t("Tastenkürzel", "Shortcuts"), icon: "keyboard", keys: ["shortcuts"], cards: shortcutCards)
    }

    private func openingCards() -> [Card] {
        let speeds = [("Instant", "Sofort", "Instant"), ("Fast", "Schnell", "Fast"), ("Normal", "Normal", "Normal"),
                      ("Slow", "Langsam", "Slow")]
        let formerly = t("Verhalten", "Behaviour")
        var aside = [Card(title: t("Wenn die Notch im Weg ist", "Out of the way"), rows: asideRows(), formerly: formerly)]
        // Das Kürzel zum Ausweichen steht nur hier: auch die Ablehnung gehört dazu.
        if model.refused { aside.append(Card(rows: [refusedNote], formerly: formerly)) }
        return [
            Card(title: t("Öffnen und Schließen", "Opening"), rows: [
                words("Notch öffnen", "Open the notch", "hover", "Normal", speeds + [("ClickOnly", "Nur Klick", "Click only")],
                      hint: t("Wenn die Maus darauf kommt", "As the pointer arrives"),
                      more: t("Bei „Sofort“ öffnet sich die Notch ohne Warten und wächst schneller. Die anderen Stufen warten kurz, damit sie nicht aufgeht, wenn die Maus nur oben vorbeikommt. Bei „Nur Klick“ öffnet sie sich nur durch Klicken.",
                              "Instant does not wait, and the notch grows faster. The others wait a moment, so it does not open when the pointer only passes along the top. With Click only, the pointer never opens it.")),
                words("Notch schließen", "Close the notch", "hover_close", "Normal", speeds,
                      hint: t("Wenn die Maus sie verlässt", "When the pointer leaves it")),
                words("Letzte Seite merken", "Remember your place", "keep_place", "Normal",
                      [("Off", "Aus", "Off"), ("Short", "5 s", "5 s"), ("Normal", "10 s", "10 s"), ("Long", "30 s", "30 s")],
                      hint: t("So lange öffnet sich die Notch wieder dort, wo Sie waren",
                              "Come back in time and pick up where you left off")),
                toggle("Bei Berührung vergrößern", "Lift on hover", "lift_on_hover",
                       hint: t("Wird etwas größer, sobald die Maus darauf ist", "Grows a little under the pointer")),
            ], formerly: formerly),
        ] + aside + [Card(title: t("Notch ausblenden", "Hide the notch"), rows: hidingRows())]
    }

    private var refusedNote: Row {
        note("Diese Tasten gehen nicht: zwei Sondertasten (⌃⌥⇧⌘) oder eine F-Taste.",
             "Those keys won't do: two modifiers (⌃⌥⇧⌘) or a function key.")
    }

    private func generalCards() -> [Card] {
        let language = Binding<String>(
            get: { model.value("language_chosen", false) ? model.value("language", "En") : "" },
            set: { v in
                let patch: [String: Any] = v.isEmpty ? ["language_chosen": false] : ["language_chosen": true, "language": v]
                model.send(["cmd": "set", "settings": patch])
            })
        return [
            Card(title: t("System", "System"), rows: [
                switchRow(t("Bei der Anmeldung starten", "Start at login"),
                          hint: t("Bereit, sobald Sie sich anmelden", "Ready as soon as you sign in"), model.login),
                picker("Sprache", "Language", language, [("", t("Wie der Mac", "Like the Mac")), ("De", "Deutsch"), ("En", "English"),
                                                         ("Es", "Español"), ("Nl", "Nederlands"), ("Fr", "Français"), ("Zh", "简体中文")],
                       hint: t("Wie der Mac: die Sprache Ihres Macs", "Like the Mac: the language your Mac uses")),
            ], formerly: t("Verhalten", "Behaviour")),
            Card(title: t("Bildschirm und Menüleiste", "Display and menu bar"), rows: displayRows(),
                 formerly: t("Anzeige", "Display")),
            Card(title: t("Sichern und laden", "Save and load"), rows: settingsFileCard().rows,
                 formerly: t("Verhalten", "Behaviour")),
        ]
    }

    private func asideRows() -> [Row] {
        let held = [("Off", "Aus", "Off"), ("Shift", "Umschalttaste", "Shift"), ("Ctrl", "Control", "Control"),
                    ("Alt", "Wahltaste", "Option"), ("Back", "Maus: zurück", "Mouse back"), ("Forward", "Maus: vorwärts", "Mouse forward")]
        let choose = { (path: String, fallback: String) in
            Picker("", selection: model.binding(path, fallback) as Binding<String>) {
                ForEach(held, id: \.0) { Text(t($0.1, $0.2)).tag($0.0) }
            }
            .labelsHidden().fixedSize()
        }
        var rows = [
            Row(t("Notch kurz wegschieben", "Move notch aside"), hint: t("Taste halten und mit der Maus zur Notch: Sie macht Platz für das, was darunter liegt", "While you hold"),
                keywords: held.map { t($0.1, $0.2) }.joined(separator: " "),
                more: t("Solange Sie die Taste halten, erreichen Klicks, was unter der Notch liegt. Eine Taste der Tastatur wirkt, wenn die Maus bei der Notch ist, eine Seitentaste der Maus, wenn Sie sie auf der Notch drücken. Nach dem Loslassen kommt die Notch zurück, sobald die Maus weg ist.",
                        "While you hold, clicks reach what is underneath. A key counts while the pointer is near the notch, a side button when you press it on the notch. Once you let go, it returns as soon as the pointer leaves its place.")) {
                HStack(spacing: 6) {
                    choose("aside.first", "Shift")
                    choose("aside.second", "Forward")
                }
            },
            words("Immer ausweichen: Maustaste", "Lock it aside", "aside.lock", "Back",
                  [("Off", "Aus", "Off"), ("Back", "Maus: zurück", "Mouse back"), ("Forward", "Maus: vorwärts", "Mouse forward")],
                  hint: t("Auf der Notch drücken schaltet es ein, an derselben Stelle nochmals drücken aus", "Press once to lock, again to unlock"),
                  more: t("Ist es eingeschaltet, weicht die Notch von selbst aus, sobald die Maus näher kommt, und kehrt zurück, wenn sie weg ist. Drücken Sie zum Einschalten die Maustaste auf der Notch und zum Ausschalten an derselben Stelle. Nach einem Neustart ist es ausgeschaltet.",
                          "Locked, the notch moves aside by itself as soon as the pointer comes close, and returns once it is gone. Press the button on the notch, and in the same place to unlock it; the keys work anywhere. After a restart it is unlocked.")),
            Row(t("Immer ausweichen: Tastenkürzel", "Lock it with the keyboard"), hint: t("Schaltet es überall ein und aus", "Works anywhere")) {
                shortcutField("aside")
            },
            words("Abstand beim Ausweichen", "Moves aside from", "aside.reach", "Normal",
                  [("Touch", "Erst auf der Notch", "On the notch"), ("Close", "Nah", "Close by"), ("Normal", "Normal", "Normal"),
                   ("Far", "Weit weg", "Far away")],
                  hint: t("Wie nah die Maus kommen darf, wenn „Immer ausweichen“ an ist", "How close the pointer gets while locked")),
        ]
        rows[0].stamp = [model.value("aside.first", "Shift"), model.value("aside.second", "Forward")]
        return rows
    }

    private func hidingRows() -> [Row] {
        [
            toggle("Auf Bildschirmfotos verbergen", "In screen captures", "hide_in_capture", false,
                   hint: t("Auch in Aufnahmen und beim Teilen des Bildschirms", "Hidden from screenshots and calls"),
                   more: t("Manche Aufnahmeprogramme zeigen sie trotzdem.", "Some recording apps still show it.")),
            toggle("Im Vollbild verbergen", "In full screen", "hide_fullscreen",
                   hint: t("Bei Spielen, Videos und Präsentationen", "Games, videos and presentations")),
        ]
    }

    private func shortcutCards() -> [Card] {
        let row = { (action: String, title: String, hint: String) -> Row in
            var hint = hint
            let needs = ["planner": "todo", "new_task": "todo", "timer": "pomodoro", "drink": "water"]
            let page = action.hasPrefix("page.") ? String(action.dropFirst(5)) : needs[action]
            if let page, !model.value("pages." + page, true) {
                hint = t("Die Seite ist ausgeschaltet", "Its page is off")
            }
            if model.bar.hotkeys.taken.contains(action) {
                hint = t("Diese Tasten nutzt schon ein anderes Programm", "Another program already uses these keys")
            }
            return Row(title, hint: hint) { shortcutField(action) }
        }
        var cards = [
            Card(rows: [note("Ab Werk ist nichts belegt. Ein Kürzel braucht zwei Sondertasten oder eine F-Taste.",
                             "Nothing is assigned out of the box. A shortcut needs two modifiers or a function key.")]),
            Card(title: t("Öffnen und Schließen", "Open and close"), rows: [
                row("open", t("Notch öffnen", "Open the notch"), t("Nochmals drücken schließt", "Press again to close it")),
                row("close", t("Notch schließen", "Close the notch"), t("Auch wenn die Maus noch darauf ist", "Even with the pointer still on it")),
                row("settings", t("Einstellungen", "Settings"), t("Öffnet dieses Fenster", "Opens this window")),
            ]),
            Card(title: t("Auf einer Seite öffnen", "Open on a page"), rows: Self.pageKeys.map { row("page." + $0, pageName($0), "") }
                 + [row("planner", t("Kalender", "Calendar"), t("Der ganze Monat, mit Ihren Aufgaben", "The whole month, with your tasks"))]),
            Card(title: t("Aktionen", "Actions"), rows: [
                row("dnd", t("Nicht stören", "Do not disturb"), t("Schaltet es ein und aus", "Turns it on and off")),
                row("timer", t("Timer", "Timer"), t("Startet und pausiert den Timer", "Starts and pauses it")),
                row("minimal", t("Minimal", "Minimal"), t("Schaltet es ein und aus", "Turns it on and off")),
                row("mic", t("Mikrofon stummschalten", "Mute microphone"), t("Schaltet das Mikrofon stumm und wieder an", "Turns it off and on")),
                row("drink", t("Trinken eintragen", "Log a drink"), t("Zählt auf der Seite „Wasser“ einen Schluck dazu", "Adds a sip on the Water page")),
                row("new_task", t("Neue Aufgabe", "New task"), t("Öffnet Aufgaben, bereit zum Schreiben", "Opens Tasks, ready to type")),
            ]),
        ]
        if model.refused {
            cards.insert(Card(rows: [refusedNote]), at: 1)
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

    private func displayRows() -> [Row] {
        var screens = [("primary", t("Hauptbildschirm", "Main display"))]
        screens += NSScreen.screens.map { ($0.uuid, "\($0.localizedName) (\(Int($0.frame.width))×\(Int($0.frame.height)))") }
        screens += [("mouse", t("Wo die Maus ist", "Where the mouse is")), ("work", t("Wo Sie arbeiten", "Where you work"))]
        let hint = switch FollowKind(rawValue: model.monitor.wrappedValue) {
        case .mouse: t("Die Notch folgt der Maus auf den anderen Bildschirm", "Follows the pointer to another display")
        case .work: t("Die Notch folgt dem Fenster, das Sie gerade nutzen", "Follows the window you use")
        case nil: t("Die Notch sitzt immer mittig oben auf diesem Bildschirm. Fehlt er, auf dem Hauptbildschirm.",
                    "The notch always sits top centre on this display, or on the main display while it is missing.")
        }
        return [
                picker("Bildschirm für die Notch", "The notch is on", model.monitor, screens, hint: hint),
                Row(t("Menüleiste nicht verdecken", "Accessibility"),
                    hint: t("Mit der Freigabe „Bedienungshilfen“ bleibt die geschlossene Notch so schmal, dass sie keine Einträge verdeckt. Ohne die Freigabe ist sie höchstens 250 Punkte breit.",
                            "With it the closed notch stays narrow enough to cover no menu bar items. Without it, at most 250 points."),
                    mac: true) {
                    if model.trusted {
                        Text(t("Erlaubt", "Allowed")).foregroundStyle(.secondary)
                    } else {
                        Button(t("Erlauben …", "Allow…")) { MenuBarWatch.askForTrust() }
                    }
                },
        ]
    }
}

// MARK: Aussehen

extension SettingsView {
    var appearance: [Part] {
        [
            Part(id: "general", title: t("Allgemein", "General"), icon: "gearshape", cards: generalCards),
            Part(id: "opening", title: t("Öffnen und Schließen", "Open and close"), icon: "cursorarrow.motionlines",
                 keys: ["hover", "hover_close", "keep_place", "lift_on_hover", "aside", "shortcuts.aside",
                        "hide_fullscreen", "hide_in_capture"], cards: openingCards),
            Part(id: "look", title: t("Aussehen", "Look"), icon: "paintpalette",
                 keys: ["style", "frost_glass", "liquid_glass", "classic_look", "smoke_look", "light_look", "follow_rusty_alone",
                        "scale", "notch_width"],
                 cards: { lookCards() + [sizeCard()] }),
            Part(id: "closed", title: t("Geschlossene Notch", "Closed notch"), icon: "rectangle.topthird.inset.filled",
                 keys: ["minimal", "closed_hidden", "closed_battery", "battery_style", "clock_date", "time_format", "date_format",
                        "equalizer", "video_thumb", "closed_cover", "closed_music"],
                 cards: { batteryCards() + [clockCard(), closedMusicCard()] }),
            Part(id: "mascot", title: t("Maskottchen", "Mascot"), icon: "face.smiling",
                 keys: ["mascot", "mascot_after_s", "mascot_kind", "mascot_tint", "mascot_name", "agent_mascots",
                        "mascot_mood", "mascot_own"], cards: mascotCards),
        ]
    }

    /// Normal, dünne Linie oder gar nichts (`closed_hidden` der Vorlage).
    private var closedRow: Row {
        let choice = Binding<Int>(
            get: { !model.value("minimal", false) ? 0 : model.value("closed_hidden", false) ? 2 : 1 },
            set: { model.send(["cmd": "set", "settings": ["minimal": $0 > 0, "closed_hidden": $0 == 2]]) })
        let hint = switch choice.wrappedValue {
        case 1: t("Nur ein dünner Strich bleibt. Bewegen Sie die Maus dorthin, und die Notch kommt hervor; Meldungen erscheinen weiterhin.",
                  "Only a thin line stays. Move the pointer to it and the notch comes out; notices still appear.")
        case 2: t("Wie Minimal, nur ohne den Strich. Bewegen Sie die Maus zur Mitte des oberen Rands, dann kommt die Notch hervor.",
                  "Like Minimal, but without the line. Move the pointer to the middle of the top edge and it comes out.")
        default: ""
        }
        var row = picker("Form", "Shape", choice,
                         [(0, t("Normal", "Normal")), (1, t("Minimal", "Minimal")), (2, t("Ausgeblendet", "Hidden"))], hint: hint)
        // So hieß die Zeile früher.
        row.keywords = t("Geschlossene Notch", "Closed notch")
        return row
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
        let styles = [("Classic", t("Klassisch", "Classic")), ("Smoke", t("Rauchglas", "Smoke")),
                      ("Frost", t("Milchglas", "Frosted")), ("Liquid", "Liquid Glass"), ("Light", t("Hell", "Light"))]
        var stylesRow = Row(t("Stil Klassisch Rauchglas Milchglas Liquid Glass Hell Rusty Files",
                              "Style Classic Smoke Frosted Liquid Glass Light Rusty Files"), wide: true) {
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
            }
        stylesRow.stamp = [follow, style, model.lookStamp, RustyFiles.appURL != nil]
        var cards = [Card(rows: [stylesRow])]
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
        let title = t("Fertige Varianten", "Preset")
        var row = Row(title + " " + names.joined(separator: " "), wide: true) {
            HStack(spacing: 4) {
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    tile(name, chosen: chosen == i) {
                        model.send(["cmd": "style_look", "index": i < presets ? i as Any : NSNull()])
                    } _: { sample(style + ":" + (i < presets ? String(i) : "own")) }
                }
            }
        }
        row.stamp = [style, names, presets, chosen, model.lookStamp]
        return Card(title: title, rows: [row])
    }

    /// Die Regler, zugeklappt; die Suche findet sie trotzdem.
    private func advancedCard() -> Card {
        let title = t("Erweitert", "Advanced")
        var rows = [Row(title, hint: t("Jedes Detail selbst einstellen", "Fine-tune every detail yourself")) {
            Toggle("", isOn: Binding(get: { model.advanced }, set: { model.advanced = $0 })).labelsHidden().toggleStyle(.switch)
        }]
        if model.advanced || looking {
            rows += (model.looks["knobs"] as? [[String: Any]] ?? []).map { knob in
                var row = knobRow(knob)
                row.reveal = { model.advanced = true }
                return row
            }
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

    private func sizeCard() -> Card {
        let scale: Double = model.value("scale", 1.0)
        return
        Card(title: t("Größe", "Size"), rows: [
                Row(t("Größe der Notch", "Notch size"), hint: "80–160 %") {
                    HStack {
                        Slider(value: Binding(get: { scale }, set: { model.binding("scale", 1.0).wrappedValue = ($0 * 20).rounded() / 20 }),
                               in: 0.8...1.6).frame(width: 200)
                        Text("\(Int((scale * 100).rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                },
                words("Breite der offenen Notch", "Width when open", "notch_width", "Normal",
                      [("Normal", "Normal", "Normal"), ("Wide", "Breit", "Wide"), ("ExtraWide", "Sehr breit", "Extra wide")],
                      hint: t("Macht die offene Notch breiter, nicht höher", "More room in the top row, the same height")),
        ], formerly: t("Größe und Inhalt", "Size and content"))
    }

    private func batteryCards() -> [Card] {
        let battery = model.value("battery_style", "Block")
        let batteries = [("Block", t("Block", "Block")), ("Ring", t("Ring", "Ring")), ("Symbol", t("Symbol", "Symbol")),
                         ("Level", t("Mit Prozent", "With percent"))]
        let formerly = t("Größe und Inhalt", "Size and content")
        return [
            Card(rows: [closedRow], formerly: formerly),
            Card(title: t("Akku", "Battery"), rows: [
                words("Akkustand zeigen", "Battery", "closed_battery", "Always",
                      [("Always", "Immer", "Always"), ("Low", "Nur wenn schwach", "When low"), ("Never", "Nie", "Never")],
                      hint: t("Der Ihres Macs, in der geschlossenen Notch", "Your Mac's, on the closed notch")),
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
            ], formerly: formerly),
        ]
    }

    private func clockCard() -> Card {
        Card(title: t("Datum und Uhrzeit", "Date and time"), rows: [
            words("Zeitformat", "Time format", "time_format", "System",
                  [("System", "Wie der Mac", "Like the Mac"), ("H24", "24 h", "24 h"), ("H12", "12 h", "12 h")]),
            words("Datumsformat", "Date format", "date_format", "Full",
                  [("Full", "Ausführlich", "Full"), ("Short", "Kurz", "Short"), ("DayMonth", "Tag und Monat", "Day and month"),
                   ("Numeric", "Zahlen", "Numbers")]),
            toggle("Datum neben der Uhrzeit", "Date on the closed notch", "clock_date", false,
                   hint: t("In der geschlossenen Notch", "Next to the time")),
        ])
    }

    /// Ein ganzer Charakter oder, was davon einzeln gewählt ist ("Character").
    private func visitCards() -> [Card] {
        let antics = model.state["antics"] as? [String: Any] ?? [:]
        let count = model.state["antics_count"] as? [Int] ?? [0, 0]
        let own = model.state["antics_own"] as? Bool ?? false
        let open = model.showsAntics || looking
        let mood = Binding<String>(get: { own ? "Own" : model.value("mascot_mood", "Quiet") },
                                   set: { if $0 != "Own" { model.send(["cmd": "mood", "mood": $0]) } })
        let title = t("Wobei das Maskottchen mitmacht", "Character")
        let sub = count.first == 0
            ? t("Nur bei Abwesenheit", "Only appears when you're away")
            : model.t("{0} von {1} Anlässen; zum Auswählen klicken", "Does {0} of {1} things; click to choose",
                      "\(count.first ?? 0)", "\(count.last ?? 0)")
        let moods = [("Quiet", t("Ruhig", "Quiet")), ("Normal", t("Normal", "Normal")), ("Playful", t("Verspielt", "Playful"))]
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
        var cards = [Card(title: t("Wann das Maskottchen kommt", "Visits"), rows: [head])]
        guard open else { return cards }
        let does = { (key: String, title: String, hint: String) in
            switchRow(title, hint: hint, Binding(get: { antics[key] as? Bool ?? false },
                                                 set: { model.send(["cmd": "antic", "key": key, "on": $0]) }))
        }
        let group = { (key: String, title: String, hint: String) -> [Row] in
            let on = antics[key] as? Bool ?? false
            let binding = Binding(get: { antics[key] as? Bool ?? false },
                                  set: { model.send(["cmd": "antic", "key": key, "on": $0]) })
            return doesRows(key, title, hint, binding, open: on && (model.openDoes == key || looking))
        }
        var awake: [Row] = []
        awake += group("celebrates", t("Trinkt und feiert mit", "Drinks and celebrates with you"),
                 t("Wasser, Pausen, die letzte Aufgabe des Tages, ein fertiger KI-Helfer",
                   "Water, breaks, the last task of the day, an AI helper that is done"))
        awake += group("worries", t("Schaut besorgt bei schwachem Akku", "Worries about the battery"),
                   t("Bei Mac und Geräten; erleichtert, wenn das Ladegerät steckt",
                     "Your Mac's and your devices', and is relieved once you plug in"))
        awake += group("notices", t("Spielt in den Meldungen mit", "Acts in the notices"),
                   t("Frisst Downloads, packt Updates aus, knipst bei Bildschirmfotos",
                     "Eats downloads, unwraps updates, photographs snips"))
        awake += group("lingers", t("Bleibt, wenn Sie zurückkommen", "Stays when you come back"),
                   t("Schaut der Maus zu und gähnt nach langem Ruhezustand",
                     "Watches the pointer, and yawns after your Mac slept long"))
        awake += group("petted", t("Lässt sich streicheln", "Likes to be petted"),
                   t("Ein Klick und es lächelt; zu viele machen es schwindlig",
                     "A click makes it smile; too many make it dizzy"))
        cards.append(Card(title: t("Während Sie den Mac nutzen", "While you use your Mac"), rows: awake))
        // Was „Verspielt“ dazu tut, steht für sich: man sieht, was sich ändert.
        var playful: [Row] = []
        playful += group("music", t("Wiegt sich zur Musik", "Sways to your music"),
                 t("Wenn ein Titel beginnt, höchstens alle zehn Minuten",
                   "When a song starts, once every ten minutes at most"))
        playful += group("keys", t("Reagiert auf Tasten und Tastenkürzel", "Reacts to keys and shortcuts"),
                   t("Feststelltaste, Lautstärke, Helligkeit, „Nicht stören“ und Pomodoro",
                     "Caps Lock, volume, brightness, Do not disturb and Pomodoro"))
        playful += group("calls", t("Bemerkt Kamera und Mikrofon", "Notices the camera and microphone"),
                   t("Es zwinkert, wenn ein Programm Kamera oder Mikrofon nutzt",
                     "A wink when a program starts using them"))
        cards.append(Card(title: t("Zusätzlich bei „Verspielt“", "Playful also does"), rows: playful))
        cards.append(Card(title: t("Immer", "Always"), rows:
            doesRows("helpers", t("In den Meldungen Ihrer KI-Helfer", "In your AI helpers' notices"),
                     t("Bei jeder Stufe; ausgeschaltet erscheint es in der Meldung, ohne sich zu bewegen",
                       "With any character; switched off, it tells you without moving"),
                     nil, open: model.openDoes == "helpers" || looking)
            + [note("Öffnen Sie eine Zeile, um eine einzelne Animation abzuschalten. Unabhängig von dieser Wahl kommt das Maskottchen, wenn Sie weg sind, und arbeitet mit Ihren KI-Helfern mit, die eigene Einstellungen haben.",
                    "Open a row to switch off a single animation. Whatever you choose here, it still comes out when you're away and works along with your AI helpers, which have their own settings.")]))
        return cards
    }

    /// Die Zeile einer Gruppe (mit ihrem Schalter, falls sie einen hat) und,
    /// aufgeklappt, jede ihrer Animationen. Offen ist höchstens eine.
    private func doesRows(_ group: String, _ title: String, _ hint: String, _ isOn: Binding<Bool>?, open: Bool) -> [Row] {
        let bits = (model.state["antic_bits"] as? [[String: Any]] ?? []).filter { $0["group"] as? String == group }
        let shown = isOn?.wrappedValue ?? true
        var head = Row(title, hint: hint) {
            HStack(spacing: 12) {
                if shown && !bits.isEmpty {
                    Button { model.openDoes = open ? nil : group } label: {
                        Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(t("Animationen zeigen", "Show animations"))
                }
                if let isOn { Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch) }
            }
        }
        head.stamp = [shown, open, bits.count]
        head.reveal = { model.showsAntics = true }
        guard open else { return [head] }
        return [head] + bits.map { bit in
            let key = bit["key"] as? String ?? ""
            let words = bitWords(key)
            var row = switchRow(words.0, hint: words.1, Binding(get: { bit["on"] as? Bool ?? false },
                                                                set: { model.send(["cmd": "antic_bit", "key": key, "on": $0]) }))
            row.indent = true
            row.reveal = {
                model.showsAntics = true
                model.openDoes = group
            }
            return row
        }
    }

    /// Wann eine Animation kommt, und was die Figur dann tut.
    private func bitWords(_ key: String) -> (String, String) {
        switch key {
        case "Drinks": (t("Ein Schluck Wasser", "A drink of water"),
            t("Trinkt mit Ihnen", "Drinks along with you"))
        case "Goals": (t("Etwas geschafft", "Something achieved"),
            t("Ihr Trinkziel ist erreicht oder ein KI-Helfer ist fertig: es strahlt", "Your water goal, or an AI helper that is done: it beams"))
        case "AllDone": (t("Die letzte Aufgabe des Tages", "The last task of the day"),
            t("Springt zwischen Sternen", "Jumps among the stars"))
        case "Rounds": (t("Die Runden des Pomodoro", "Pomodoro rounds"),
            t("Kaffee in der Pause, ernster Blick beim Konzentrieren", "A coffee for the break, a serious look for focus"))
        case "LowBattery": (t("Der Akku des Mac", "Your Mac's battery"),
            t("Macht sich Sorgen, wenn er fast leer ist, bis Sie das Ladegerät anschließen", "Worries when it runs low, until you plug in"))
        case "Charger": (t("Das Ladegerät", "The charger"),
            t("Lädt sich mit Energie auf und hält ein Schild hoch, wenn die Ladegrenze erreicht ist", "Lights up, and holds a shield once the limit is reached"))
        case "LowDevice": (t("Ein Gerät mit fast leerem Akku", "A device running low"),
            t("Wird selbst ganz schlapp", "Runs out of strength along with it"))
        case "Downloads": (t("Downloads und Dateien", "Downloads and files"),
            t("Frisst, was in der Ablage ankommt", "Eats what lands on the Shelf"))
        case "Thirst": (t("Zeit zu trinken", "Time to drink"),
            t("Schaut durstig auf einen Tropfen", "Looks thirstily at a drop"))
        case "Network": (t("Internet weg und wieder da", "Internet goes and comes back"),
            t("Ein Stecker löst sich und rastet wieder ein", "A pulled plug, which clicks together again"))
        case "Headphones": (t("Kopfhörer verbunden", "Headphones connected"),
            t("Setzt selbst Kopfhörer auf und nickt im Takt", "Puts on its own and nods along"))
        case "Controller": (t("Gamecontroller verbunden", "Controller connected"),
            t("Spielt kurz damit", "Plays with it for a moment"))
        case "Updates": (t("Neue Versionen von Brimsy", "New versions of Brimsy"),
            t("Ein Geschenk und danach ein Partyhut", "A present, and a party hat afterwards"))
        case "Tasks": (t("Fällige Aufgaben und Timer", "Tasks that are due, and timers"),
            t("Ein Wecker; ein Zwinkern bei „Fertig“, ein Gähnen beim Verschieben", "An alarm clock; a wink when it's done, a yawn when it's snoozed"))
        case "Questions": (t("Fragen von Brimsy", "Questions from Brimsy"),
            t("Sein Gesicht folgt Ihrer Maus zu Ja oder Nein", "Its face follows your mouse to Yes or No"))
        case "Snips": (t("Bildschirmfotos", "Screen snips"),
            t("Macht das Foto mit seiner Kamera", "Takes the photo with its camera"))
        case "Stays": (t("Nach der Begrüßung", "After saying hello"),
            t("Bleibt kurz und schaut der Maus zu", "Stays a moment and watches the pointer"))
        case "WakesUp": (t("Nach langem Ruhezustand", "When your Mac slept long"),
            t("Gähnt und streckt sich", "Yawns and stretches"))
        case "Dizzy": (t("Viele Klicks hintereinander", "Many clicks in a row"),
            t("Ihm wird schwindlig", "Makes it dizzy"))
        case "CapsLock": (t("Feststelltaste", "Caps Lock"),
            t("Ruft laut und atmet auf, wenn sie wieder aus ist", "Shouts, and breathes out when it's off"))
        case "Loud": (t("Sehr lauter Ton", "Very loud sound"),
            t("Der Lautsprecher pustet es nach hinten", "The speaker blows it back"))
        case "Mute": (t("Ton stummgeschaltet", "Sound muted"),
            t("Ein Kreuz hält ihm den Mund zu; ist der Ton wieder da, atmet es auf", "A cross covers its mouth, and it breathes again when sound returns"))
        case "MicMute": (t("Mikrofon stumm", "Microphone muted"),
            t("Sieht zu, wie das Mikrofon durchgestrichen wird, und zwinkert, wenn es wieder an ist", "Watches it get crossed out, and winks when it's back"))
        case "Bright": (t("Sehr heller Bildschirm", "Very bright screen"),
            t("Setzt eine Sonnenbrille auf", "Puts on sunglasses"))
        case "Dark": (t("Sehr dunkler Bildschirm", "Very dark screen"),
            t("Bekommt riesige Augen", "Its eyes grow huge"))
        case "Dnd": (t("Nicht stören", "Do not disturb"),
            t("Setzt eine Schlafmaske auf und streckt sich danach", "Puts on a sleep mask, and stretches when it's over"))
        case "Timer": (t("Das Tastenkürzel für den Pomodoro", "The Pomodoro shortcut"),
            t("Ernster Blick oder Kaffee, je nachdem, ob Arbeit oder Pause beginnt", "A serious look, a coffee or a rest, depending on what starts"))
        case "Camera": (t("Kamera", "Camera"),
            t("Zwinkert ihr zu", "Winks at it"))
        case "Microphone": (t("Mikrofon", "Microphone"),
            t("Legt den Kopf schief und hört zu", "Tilts its head and listens"))
        case "HelperWaits": (t("Wartet auf Sie", "Waiting for you"),
            t("Hüpft, damit Sie es bemerken", "Hops to get your attention"))
        case "HelperDone": (t("Arbeit fertig", "Finished its work"),
            t("Jubelt in der Meldung", "Cheers in the notice"))
        case "HelperFails": (t("Wegen eines Fehlers angehalten", "Stopped by an error"),
            t("Erschrickt und macht sich klein", "Gets a fright and shrinks"))
        default: (key, "")
        }
    }

    private var afterOptions: [(Int, String)] {
        let now = model.value("mascot_after_s", 90)
        let named = [30: "30 s", 60: "1 min", 90: t("1,5 min", "1.5 min"), 180: "3 min"]
        return Set(named.keys).union([now]).sorted().map { ($0, named[$0] ?? "\($0) s") }
    }

    private func mascotCards() -> [Card] {
        if let id = mascotFor, let h = model.helpers.first(where: { $0["id"] as? String == id }) {
            return helperMascotCards(id, h)
        }
        let kind: Binding<String> = model.binding("mascot_kind", "Bolitas")
        let tint: Binding<String> = model.binding("mascot_tint", "Own")
        let own = [
            Card(rows: [
                toggle("Maskottchen", "Mascot", "mascot",
                       hint: t("Kommt, wenn niemand am Mac ist", "Comes out when you're away"),
                       more: t("Erscheint nicht bei Musik, im Vollbild oder im Minimalmodus.",
                               "It doesn't appear while music is playing, in full screen or in minimal mode.")),
                Row(t("Maskottchen", "Mascot") + " " + mascotKinds.map { t($0.1, $0.2) }.joined(separator: " "), wide: true) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        ForEach(mascotKinds, id: \.0) { k in
                            tile(t(k.1, k.2), chosen: kind.wrappedValue == k.0) { kind.wrappedValue = k.0 } _: {
                                MascotImage(engine: model.bar.engine, kind: k.0, tint: tint.wrappedValue)
                                    .frame(width: 110, height: 30).clipped()
                            }
                        }
                    }
                },
                picker("Farbe", "Color", tint, mascotTints.map { ($0.0, t($0.1, $0.2)) }),
                text("Name", "Name", "mascot_name"),
                picker("Kommt nach", "Appears after", model.binding("mascot_after_s", 90), afterOptions,
                       hint: t("So lange ohne Maus und Tastatur", "Without touching the mouse or keyboard")),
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
        selected = "ai"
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
        var rows = [switchRow(t("Eigenes Maskottchen", "Own mascot"),
                              Binding(get: { own }, set: { set($0, nil, "") }))]
        if own {
            let kind = mascot?["kind"] as? String ?? "Bolitas"
            let tint = Binding(get: { mascot?["tint"] as? String ?? "Own" }, set: { set(true, "tint", $0) })
            rows.append(Row(t("Maskottchen", "Mascot"), wide: true) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(mascotKinds, id: \.0) { k in
                        tile(t(k.1, k.2), chosen: kind == k.0) { set(true, "kind", k.0) } _: {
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
