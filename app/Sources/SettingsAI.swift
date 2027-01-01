import AppKit
import SwiftUI

private extension Dictionary where Key == String, Value == Any {
    var helperID: String { self["id"] as? String ?? "" }
}

// MARK: KI-Helfer und Über

extension SettingsView {
    var aiPart: Part {
        Part(id: "ai", title: t("KI-Helfer", "AI helpers"), icon: "bubble.left.and.bubble.right",
             keys: ["agent_sessions", "agents"], cards: { linkCards() + agentCards() })
    }

    /// „Über Brimsy“ mit seiner Unterseite „Was ist neu“.
    var aboutParts: [Part] {
        [
            Part(id: "about", title: t("Über Brimsy", "About Brimsy"), icon: "info.circle", cards: aboutCards),
            Part(id: "news", title: t("Was ist neu", "What's new"), icon: "sparkles", parent: "about", cards: newsCards),
        ]
    }

    private func linkCards() -> [Card] {
        let rex = Binding<Bool>(get: { model.state["rex"] as? Bool ?? false },
                                set: { model.send(["cmd": "rex", "on": $0]) })
        let done = Binding<Bool>(get: { model.state["keep_done"] as? Bool ?? false },
                                 set: { model.send(["cmd": "keep_done", "on": $0]) })
        let formerly = t("Verbindungen", "Connections")
        var cards: [Card] = [Card(rows: [note(
            "Verbinden Sie einen KI-Helfer: Die Notch zeigt, was er gerade tut, ein Maskottchen spielt es nach, und Sie bekommen eine Meldung, wenn er fertig ist oder Sie braucht. Eine Session ist ein laufendes Gespräch mit einem KI-Helfer.",
            "Connect one and the notch shows what it is doing, with a mascot acting it out, and tells you when it is done or needs you.")],
            formerly: formerly)]
        if let problem = model.problem {
            cards.append(Card(rows: [Row(problem, wide: true) { Text(problem).foregroundStyle(.red) }], formerly: formerly))
        }
        cards.append(Card(title: t("Verbindungen", "Connections"), rows: model.helpers.map { helperRow($0) } + [note(
            "Fügt den Einstellungen jedes Helfers ein paar Zeilen hinzu (vorher entsteht eine Sicherung) und entfernt sie beim Ausschalten. Brimsy nutzt nur die Art des Schritts und den Ordnernamen; alles andere wird verworfen.",
            "Adds a few lines to the settings of each one (a backup is made first), and removes them when you turn it off. Brimsy only uses the kind of step and the folder's name, and drops the rest.")]))
        var tools = model.custom.map { customRow($0) }
        if !tools.isEmpty {
            tools.append(note("Statt done gehen auch working, reading, writing, running, searching, waiting, failed oder stopped. Mit --session und --folder unterscheiden Sie mehrere Aufgaben. Mit --progress 45 und --detail \"Kopieren\" sehen Sie, wie weit es ist.",
                              "Instead of done you can send working, reading, writing, running, searching, waiting, failed or stopped. Use --session and --folder to tell jobs apart. Add --progress 45 and --detail \"Copying\" to show how far it is."))
        }
        tools.append(Row(t("Eigenes Werkzeug hinzufügen", "Add your own tool"),
                         keywords: t("Ein Skript oder Programm von Ihnen", "A script or program of yours"), wide: true) {
            AddTool(model: model)
        })
        cards.append(Card(title: t("Eigene Werkzeuge", "Your own tools"), rows: tools, formerly: formerly))
        cards.append(Card(rows: [
            switchRow(t("Fertige Sessions weiter anzeigen", "Keep showing finished sessions"),
                      hint: t("Das Maskottchen der Session schläft dort weiter, bis Sie das Programm schließen.",
                              "Their mascot sleeps behind the working ones while the program is still running."), mac: true, done),
            switchRow(t("Terminals aus Rex anzeigen und bedienen", "Show and use Rex terminals"),
                      hint: t("Ein Klick auf die Karte einer Session in Rex zeigt ihr Terminal in der Notch.",
                              "Clicking a session card opens its Rex terminal in the notch."), mac: true, rex),
        ], formerly: formerly))
        return cards
    }

    private func customRow(_ c: [String: Any]) -> Row {
        let id = c.helperID
        return Row(c["name"] as? String ?? id) {
            HStack {
                Button(t("Befehl kopieren", "Copy command")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c["command"] as? String ?? "", forType: .string)
                }
                Button(t("Test", "Test")) { model.send(["cmd": "test_notice", "id": id]) }
                Button(role: .destructive) { model.send(["cmd": "remove_custom", "id": id]) } label: { Image(systemName: "trash") }
                Toggle("", isOn: Binding(get: { c["on"] as? Bool ?? false },
                                         set: { model.send(["cmd": "custom_on", "id": id, "on": $0]) }))
                    .labelsHidden().toggleStyle(.switch)
            }
        }
    }

    private func helperRow(_ h: [String: Any]) -> Row {
        let id = h.helperID, name = h["name"] as? String ?? h.helperID
        let found = h["found"] as? Bool ?? false
        let linked = h["linked"] as? Bool ?? false
        let approve = approveHint(id, linked: linked)
        var row = Row(name, keywords: linked ? moreWords() + " " + (approve ?? "") : "", wide: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name)
                    if !found { Text(t("nicht gefunden", "not found")).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Toggle("", isOn: Binding(get: { linked }, set: { model.send(["cmd": "link", "helper": id, "on": $0]) }))
                        .labelsHidden().toggleStyle(.switch).disabled(!found && !linked)
                }
                if let approve { Text(approve).font(.caption).foregroundStyle(.secondary) }
                if linked { moreOf(h).padding(.leading, 18) }
            }
        }
        // Alles, was die Zeile zeigt, auch in `moreOf`.
        row.stamp = [name, found, linked, approve ?? "", h["mascot"] as? NSObject ?? NSNull(), model.value("mascot", true),
                     model.value("mascot_kind", "Bolitas"), model.value("mascot_tint", "Own"),
                     model.value("agent_sessions.figures", true), model.value("agent_sessions.names", "Auto"), model.lookStamp]
        return row
    }

    /// Die Texte des aufgeklappten Teils, für die Suche.
    private func moreWords() -> String {
        var words = [t("Namen der Sessions", "Session names"), t("Automatisch", "Automatic"),
                     t("Die Wahl zu den Sessions gilt für alle Ihre Helfer.", "What you choose for sessions counts for all your helpers.")]
        if model.value("mascot", true) {
            words += [t("Sein Maskottchen", "Its mascot"), t("Welches, seine Farbe und sein Name", "Which one, its color and its name"),
                      t("Anpassen", "Personalize"),
                      t("Ein anderes Maskottchen für jede Session", "A different figure for each session"),
                      t("Die Farbe bleibt die des Helfers", "The colour stays the helper's")]
        }
        return words.joined(separator: " ")
    }

    func approveHint(_ helper: String, linked: Bool) -> String? {
        switch linked ? helper : "" {
        case "codex": t("Einmal in Codex mit /hooks bestätigen", "Approve it once in Codex, with /hooks")
        case "hermes": t("Hermes einmal in einem Terminal öffnen und bestätigen", "Open Hermes once in a terminal and accept it")
        default: nil
        }
    }

    /// Was man unter einem verbundenen Helfer wählt: seine Figur und seine
    /// Sessions, wie `more_of` der Vorlage.
    private func moreOf(_ h: [String: Any]) -> some View {
        let id = h.helperID
        let mascot = h["mascot"] as? [String: Any]
        let own = mascot?["on"] as? Bool ?? false
        let kind = own ? mascot?["kind"] as? String ?? "Bolitas" : model.value("mascot_kind", "Bolitas")
        let tint = own ? mascot?["tint"] as? String ?? "Own" : model.value("mascot_tint", "Own")
        let names: Binding<String> = model.binding("agent_sessions.names", "Auto")
        let hint = switch names.wrappedValue {
        case "Always": t("Auch bei nur einer Session", "With just one as well")
        case "Never": t("Nur der Helfer", "Only the helper")
        default: t("Bei mehreren desselben Helfers", "With several of the same helper")
        }
        let line = { (title: String, sub: String) in
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            if model.value("mascot", true) {
                HStack {
                    line(t("Sein Maskottchen", "Its mascot"), t("Welches, seine Farbe und sein Name", "Which one, its color and its name"))
                    Spacer()
                    MascotImage(engine: model.bar.engine, kind: kind, tint: tint)
                        .frame(width: 110, height: 30).clipped()
                    Button(t("Anpassen", "Personalize")) { openHelperMascot(id) }
                }
                HStack {
                    line(t("Ein anderes Maskottchen für jede Session", "A different figure for each session"),
                         t("Die Farbe bleibt die des Helfers", "The colour stays the helper's"))
                    Spacer()
                    Toggle("", isOn: model.binding("agent_sessions.figures", true)).labelsHidden().toggleStyle(.switch)
                }
            }
            HStack {
                line(t("Namen der Sessions", "Session names"), hint)
                Spacer()
                Picker("", selection: names) {
                    Text(t("Automatisch", "Automatic")).tag("Auto")
                    Text(t("Immer", "Always")).tag("Always")
                    Text(t("Nie", "Never")).tag("Never")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .help(t("Der Name ist der des Ordners. Teilen sich zwei Sessions einen Ordner, sind es die ersten Wörter ihres Titels oder eine Nummer. Er steht auf der Agenten-Seite und in Meldungen.",
                    "The name is the folder's. When two sessions share a folder, it is the first words of their title, or a number. It shows on the page and in notices."))
            Text(t("Die Wahl zu den Sessions gilt für alle Ihre Helfer.", "What you choose for sessions counts for all your helpers."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func agentCards() -> [Card] {
        var cards: [Card] = []
        let title = t("Meldungen und Maskottchen", "Notices and mascot")
        if !anyHelper { cards.append(Card(title: title, rows: [noneYet])) }
        let done = model.value("agents.done", true)
        var rows: [Row] = []
        if anyHelper {
            rows.append(toggle("Melden, wenn fertig", "Tell me when it is done", "agents.done",
                               hint: t("Seine Antwort liegt bereit", "Its answer is ready to read")))
            if done {
                rows.append(stepper(t("Nur bei Aufgaben länger als", "Only if it took at least"),
                                    t("Schnellere Aufgaben melden sich nicht", "Anything quicker stays silent"),
                                    "agents.done_after_s", 30, 0...600, 30,
                                    { $0 == 0 ? t("Immer melden", "Always") : $0 % 60 == 0 ? "\($0 / 60) min" : "\($0) s" }))
            }
            rows.append(toggle("Melden, wenn der KI-Helfer Sie braucht", "Tell me when it needs me", "agents.waits",
                               hint: t("Wenn er auf eine Erlaubnis oder Antwort wartet", "When it waits for a permission or an answer")))
            // Nur mit einem Helfer, dessen Zahlen man lesen kann.
            if linked("claude") || linked("codex") {
                rows.append(toggle("Melden, wenn fast voll", "Nearly full", "agents.full",
                                   hint: t("Wenn das Gespräch zu 85 % voll oder ein Limit Ihres Abos zu 90 % verbraucht ist", "Its conversation, or a limit of your plan"),
                                   more: t("Meldet einmal, wenn das Gespräch 85 % erreicht und wenn ein Limit Ihres Abos 90 % erreicht. Dafür sieht Brimsy nach jeder fertigen Antwort die Zahlen an, die Claude Code und Codex auf diesem Mac speichern. Es verwendet nicht, was geschrieben wurde, und sendet nichts. Die Limits von Claude Code zählen nur, wenn „Verbrauch bei Claude abfragen“ eingeschaltet ist.",
                                           "Tells you once when the conversation passes 85%, and when a limit of your plan passes 90%. To know, Brimsy looks at the figures Claude Code and Codex keep on this Mac each time they finish an answer. It does not use what was written and sends nothing. Claude Code's limits count only with Read its limits on.")))
            }
            rows.append(toggle("Meldungen mit Ton", "With a sound", "agents.sound", false,
                               hint: t("Mit dem Ton, den Sie unter „Meldungen“ wählen", "The one you chose under Notifications")))
            if model.value("mascot", true) {
                let show: String = model.value("agents.show", "Always")
                let sub = switch show {
                case "Never": t("Das Maskottchen zeigt die Arbeit nicht", "It minds its own business")
                case "Glances": t("Es schaut kurz vorbei, wenn er etwas Neues beginnt", "A glimpse when the work changes")
                case "AlwaysButMusic": t("Läuft Musik, schaut es nur kurz vorbei", "While a song plays, just a glimpse")
                default: t("Erscheint statt der Uhr, solange der KI-Helfer arbeitet", "Instead of the clock, while it works")
                }
                rows.append(words("Maskottchen zeigt die Arbeit", "The mascot plays along", "agents.show", "Always",
                                  [("Never", "Nie", "Never"), ("Glances", "Kurz bei neuer Aufgabe", "At times"), ("Always", "Die ganze Zeit", "Always"),
                                   ("AlwaysButMusic", "Die ganze Zeit, bei Musik weniger", "Always, less with music")],
                                  hint: sub,
                                  more: t("Klicken Sie auf das Maskottchen, um zu der Arbeit zu gelangen, die es nachspielt. In der Claude-App und der Codex-App öffnet sich genau dieses Gespräch; bei den anderen und im Terminal kommt ihr Fenster nach vorn.",
                                          "Click the mascot to go to the work it acts out. In the Claude app and the Codex app that very conversation opens; with the others, and in a terminal, their window comes to the front.")))
                if show == "Always" || show == "AlwaysButMusic" { rows.append(severalRow()) }
            }
            cards.append(Card(title: title, rows: rows))
        }
        return cards
    }

    /// Wer bei mehreren vorangeht; die Auswahl kommt aus der Brücke.
    private func severalRow() -> Row {
        let choices = model.state["several"] as? [[String: Any]] ?? []
        let value = { (c: [String: Any]) -> String in
            let data = try? JSONSerialization.data(withJSONObject: c["value"] ?? "", options: [.fragmentsAllowed, .sortedKeys])
            return String(decoding: data ?? Data(), as: UTF8.self)
        }
        let options = choices.map { c -> (String, String) in
            if let name = c["name"] as? String { return (value(c), model.t("Zuerst {0}", "{0} first", name)) }
            let latest = c["value"] as? String == "Latest"
            return (value(c), latest ? t("Nur der zuletzt gefragte", "Only the latest") : t("Nebeneinander", "Side by side"))
        }
        let chosen = choices.first { $0["chosen"] as? Bool == true }
        let selection = Binding<String>(get: { chosen.map(value) ?? "" }, set: { new in
            guard let data = new.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return }
            model.send(["cmd": "several", "value": json])
        })
        let hint = switch chosen?["value"] as? String {
        case "Together": t("Je ein Maskottchen, bis zu vier", "A mascot for each, up to four")
        case "Latest": t("Der zuletzt gefragte Helfer", "The one you last asked something")
        default: t("Andere nur, wenn dieser pausiert", "The others only while it isn't working")
        }
        return picker("Wenn mehrere Helfer arbeiten", "Several at once", selection, options, hint: hint)
    }

    /// Die Seite zeichnet sich selbst (`news`); diese Zeile findet nur die Suche.
    private func newsCards() -> [Card] {
        [Card(rows: [
            Row(t("Was ist neu", "What's new")) {
                Button(t("Öffnen", "Open")) { go(News.Target("news")) }
            },
        ])]
    }

    private func aboutCards() -> [Card] {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let file = { (title: String, name: String, ext: String?) -> Row in
            Row(title) {
                Button(t("Lesen", "Read")) {
                    if let url = Bundle.main.url(forResource: name, withExtension: ext) {
                        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                configuration: NSWorkspace.OpenConfiguration())
                    }
                }
            }
        }
        let open = { (title: String, sub: String, run: @escaping () -> Void) -> Row in
            Row(title, hint: sub) { Button(t("Öffnen", "Open"), action: run) }
        }
        let web = { (url: String) in { if let url = URL(string: url) { _ = NSWorkspace.shared.open(url) } } }
        let formerly = t("Version", "Version")
        var news = Row(t("Was ist neu", "What's new"), hint: t("Was sich geändert hat", "What changed")) { EmptyView() }
        news.opens = "news"
        news.icon = "sparkles"
        return [
            Card(rows: [
                Row("Brimsy for Mac \(version) (Brimsy \(News.version))", wide: true) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Brimsy for Mac \(version) (Brimsy \(News.version))").font(.headline)
                            Text(Updater.possible
                                 ? t("Die Community-Version von Brimsy für den Mac.", "The community version of Brimsy for the Mac.")
                                 : t("Die Community-Version von Brimsy für den Mac. Sie aktualisiert sich nicht selbst.",
                                     "The community version of Brimsy for the Mac. It does not update itself."))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                },
            ], formerly: formerly),
        ] + updateCards().map { Card(title: $0.title, rows: $0.rows, formerly: formerly) } + [
            Card(rows: [news]),
            Card(title: t("Hilfe", "Help"), rows: [
                Row(t("Rundgang", "Take the tour"),
                    hint: t("Das Wichtigste in der Notch ausprobieren, in zwei Minuten", "Practise the basics in the notch, in two minutes")) {
                    Button(t("Starten", "Begin")) { model.send(["cmd": "tour"]) }
                },
                open(t("Problem melden", "Report a problem"), t("Öffnet GitHub im Browser", "Opens GitHub in your browser"),
                     web(Self.issuesURL)),
                open(t("Website", "Website"), t("Das Projekt auf GitHub", "The project on GitHub"),
                     web("https://github.com/keks-maker/brimsy-mac")),
            ], formerly: formerly),
            Card(title: t("Dateien", "Files"), rows: [
                open(t("Datenordner", "Data folder"), t("Einstellungen und gespeicherte Daten", "Your settings and saved data")) {
                    if let path = model.state["data_dir"] as? String {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
                    }
                },
            ], formerly: formerly),
            Card(title: t("Mitwirkende", "Credits"), rows: [
                open(t("Original: Brimsy für Windows von LucasDelcloo", "Original: Brimsy for Windows by LucasDelcloo"),
                     "MIT", web("https://github.com/LucasDelcloo/brimsy")),
                open(t("Basiert auf Notchi", "Built on Notchi"), t("Von NiAlCa, MIT-Lizenz", "By NiAlCa, MIT license"),
                     web("https://github.com/NiAlCa/notchi")),
            ], formerly: formerly),
            Card(title: t("Lizenzen", "Licences"), rows: [
                file("Brimsy (MIT)", "LICENSE", nil),
                file(t("Enthaltene Bibliotheken", "Bundled libraries"), "THIRD-PARTY-LICENSES", "txt"),
                file("mediaremote-adapter (BSD-3-Clause)", "mediaremote-adapter-LICENSE", "txt"),
                file("Sparkle (MIT)", "LICENSE-Sparkle", "txt"),
                file("SwiftTerm (MIT)", "LICENSE-SwiftTerm", "txt"),
            ], formerly: formerly),
        ]
    }

    /// „Problem melden“: ohne jede persönliche Angabe.
    static let issuesURL = "https://github.com/keks-maker/brimsy-mac/issues/new"
}

extension SettingsView {
    /// Die Zeilen wie `sections/updates.rs` des Originals. „Aktualisieren“ und
    /// die Seite nur, wenn es etwas zu holen gibt; eine Kopie, die sich nicht
    /// ersetzen kann (ad hoc gebaut), zeigt nichts davon.
    func updateCards() -> [Card] {
        let update = model.state["update"] as? [String: Any] ?? [:]
        guard update["possible"] as? Bool == true else { return [] }
        let status = update["status"] as? String ?? "unknown"
        let version = update["version"] as? String ?? ""
        let result: String
        switch status {
        case "checking": result = t("Wird geprüft…", "Checking…")
        case "newest": result = t("Die neueste Version ist installiert", "You have the newest version")
        case "newer": result = model.t("Version {0} ist da", "Version {0} is out", version)
        case "failed": result = t("Prüfung nicht möglich", "Could not check")
        default: result = t("Fragt GitHub", "Asks GitHub")
        }
        var rows = [
            toggle("Neue Versionen melden", "Tell me about new versions", "update_check", true,
                   hint: t("Fragt GitHub beim Start und alle 6 Stunden, ohne Ihre Daten",
                           "Asks GitHub at the start and every 6 hours, nothing about you is sent")),
            Row(t("Neue Versionen", "New versions"), hint: result) {
                Button(t("Jetzt suchen", "Check now")) { model.checkForUpdates() }
            },
        ]
        if status == "newer" {
            let step = update["step"] as? String ?? "idle"
            let percent = update["percent"] as? Int ?? 0
            let sub: String
            switch step {
            case "getting": sub = model.t("Wird geladen… {0}", "Downloading… {0}", "\(percent) %")
            case "installing": sub = t("Installation… Brimsy startet neu", "Installing… Brimsy restarts")
            case "failed": sub = t("Fehlgeschlagen. Erneut versuchen oder Seite nutzen", "It failed. Try again or use the page")
            default: sub = t("Lädt, prüft und startet Brimsy neu", "Downloads it, checks it and restarts Brimsy")
            }
            let busy = step == "getting" || step == "installing"
            if model.replaceable() {
                rows.append(Row(t("Brimsy aktualisieren", "Update Brimsy"), hint: sub) {
                    Button(t("Aktualisieren", "Update")) { model.send(["cmd": "update_install"]) }.disabled(busy)
                })
            } else {
                rows.append(Row(t("Brimsy aktualisieren", "Update Brimsy"),
                                hint: t("Brimsy darf sich hier nicht selbst ersetzen. Die neue Version von der Download-Seite laden.",
                                        "Brimsy may not replace itself here. Get the new version from the release page.")) {})
            }
            rows.append(Row(t("Download-Seite", "Release page"), hint: t("Öffnet sich im Browser", "Opens in your browser")) {
                Button(t("Öffnen", "Open")) { NSWorkspace.shared.open(Updater.page(version)) }
            })
        }
        return [Card(title: t("Updates", "Updates"), rows: rows)]
    }
}

/// Name eintippen, hinzufügen.
struct AddTool: View {
    @ObservedObject var model: SettingsModel
    @State private var name = ""

    var body: some View {
        HStack {
            TextField(model.t("Name", "Name"), text: $name).textFieldStyle(.roundedBorder)
            Button(model.t("Hinzufügen", "Add")) {
                model.send(["cmd": "add_custom", "name": name])
                name = ""
            }.disabled(name.isEmpty)
        }
    }
}
