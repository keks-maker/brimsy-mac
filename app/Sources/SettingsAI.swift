import AppKit
import SwiftUI

private extension Dictionary where Key == String, Value == Any {
    var helperID: String { self["id"] as? String ?? "" }
}

// MARK: KI-Helfer und Über

extension SettingsView {
    var aiParts: [Part] {
        let group = t("KI-Helfer", "AI helpers")
        return [
            Part(id: "links", group: group, title: t("Verbindungen", "Connections"), icon: "link",
                 keys: ["agent_sessions"], cards: linkCards),
            Part(id: "agent_page", group: group, title: t("Agenten-Seite", "Agents page"), icon: "cpu",
                 keys: ["agent_page", "claude_limits"], cards: agentPageCards),
            Part(id: "agents", group: group, title: t("Agenten-Meldungen", "Agent notices"), icon: "bubble.left",
                 keys: ["agents"], cards: agentCards),
            Part(id: "about", group: "Brimsy", title: t("Über", "About"), icon: "info.circle", cards: aboutCards),
            Part(id: "news", group: "Brimsy", title: t("Was ist neu", "What's new"), icon: "sparkles", cards: newsCards),
        ]
    }

    private func linkCards() -> [Card] {
        let rex = Binding<Bool>(get: { model.state["rex"] as? Bool ?? false },
                                set: { model.send(["cmd": "rex", "on": $0]) })
        let done = Binding<Bool>(get: { model.state["keep_done"] as? Bool ?? false },
                                 set: { model.send(["cmd": "keep_done", "on": $0]) })
        var cards: [Card] = [Card(rows: [
            switchRow(t("Fertige Sessions weiter anzeigen", "Keep showing finished sessions"),
                      hint: t("Ihre Figur schläft hinter den arbeitenden, solange das Programm läuft.",
                              "Their mascot sleeps behind the working ones while the program is still running."), done),
            switchRow(t("Terminals aus Rex anzeigen und bedienen", "Show and use Rex terminals"),
                      hint: t("Ein Klick auf die Karte einer Session in Rex zeigt ihr Terminal in der Notch.",
                              "Clicking a session card opens its Rex terminal in the notch."), rex),
        ])]
        if let problem = model.problem {
            cards.append(Card(rows: [Row(problem, wide: true) { Text(problem).foregroundStyle(.red) }]))
        }
        cards.append(Card(title: t("Verbinden trägt Hooks in die Datei des Helfers ein; vorher entsteht eine Sicherung.",
                                   "Connecting adds hooks to the helper's file; a backup is made first."),
                          rows: model.helpers.map { helperRow($0) }))
        var tools = model.custom.map { customRow($0) }
        if !tools.isEmpty {
            tools.append(note("Statt done gehen auch working, reading, writing, running, searching, waiting, failed oder stopped. Mit --session und --folder unterscheidest du mehrere Aufgaben. Mit --progress 45 und --detail \"Kopieren\" siehst du, wie weit es ist.",
                              "Instead of done you can send working, reading, writing, running, searching, waiting, failed or stopped. Use --session and --folder to tell jobs apart. Add --progress 45 and --detail \"Copying\" to show how far it is."))
        }
        tools.append(Row(t("Eigenes Werkzeug hinzufügen", "Add your own tool"), wide: true) { AddTool(model: model) })
        cards.append(Card(title: t("Eigene Werkzeuge", "Your own tools"), rows: tools))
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
        return Row(name, keywords: linked ? moreWords() : "", wide: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name)
                    if !found { Text(t("nicht gefunden", "not found")).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Toggle("", isOn: Binding(get: { linked }, set: { model.send(["cmd": "link", "helper": id, "on": $0]) }))
                        .labelsHidden().toggleStyle(.switch).disabled(!found && !linked)
                }
                if linked { moreOf(h).padding(.leading, 18) }
            }
        }
    }

    /// Die Texte des aufgeklappten Teils, für die Suche.
    private func moreWords() -> String {
        var words = [t("Namen der Sessions", "Session names"), t("Automatisch", "Automatic"),
                     t("Die Wahl zu den Sessions gilt für alle deine Helfer.", "What you choose for sessions counts for all your helpers.")]
        if model.value("mascot", true) {
            words += [t("Seine Figur", "Its mascot"), t("Welche, ihre Farbe und ihr Name", "Which one, its color and its name"),
                      t("Anpassen", "Personalize"),
                      t("Eine andere Figur für jede Session", "A different figure for each session"),
                      t("Die Farbe bleibt die des Helfers", "The colour stays the helper's")]
        }
        return words.joined(separator: " ")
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
                    line(t("Seine Figur", "Its mascot"), t("Welche, ihre Farbe und ihr Name", "Which one, its color and its name"))
                    Spacer()
                    MascotImage(engine: model.bar.engine, kind: kind, tint: tint)
                        .frame(width: 110, height: 30).clipped()
                    Button(t("Anpassen", "Personalize")) { openHelperMascot(id) }
                }
                HStack {
                    line(t("Eine andere Figur für jede Session", "A different figure for each session"),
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
            Text(t("Die Wahl zu den Sessions gilt für alle deine Helfer.", "What you choose for sessions counts for all your helpers."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func agentPageCards() -> [Card] {
        [Card(rows: [
            toggle("Kontext", "Context", "agent_page.context"),
            toggle("Tokens", "Tokens", "agent_page.tokens"),
            toggle("Limits", "Limits", "agent_page.limits"),
            toggle("Limits von Claude Code abfragen", "Ask Claude Code for its limits", "claude_limits", false,
                   hint: t("Startet `claude -p /usage` (kostet keine Tokens, geht ins Internet), nur bei offener Seite oder offenem Terminal.",
                           "Runs `claude -p /usage` (no tokens, uses the network), only while the page or a terminal is open.")),
        ])]
    }

    private func agentCards() -> [Card] {
        [
            Card(title: t("Figuren", "Mascots"), rows: [
                words("Figur ahmt nach", "Mascot plays along", "agents.show", "Always",
                      [("Never", "Nie", "Never"), ("Glances", "Kurz bei jedem Schritt", "A glance at each step"),
                       ("Always", "Solange gearbeitet wird", "While working")]),
                words("Bei mehreren", "With several", "agents.several", "Together",
                      [("Together", "Eine Figur je Helfer", "One mascot each"), ("Latest", "Der zuletzt angesprochene", "The last one asked")]),
            ]),
            Card(title: t("Meldungen", "Notices"), rows: [
                toggle("Wenn fertig oder mit Fehler", "When done or failed", "agents.done"),
                numbers("Fertig erst melden ab", "Report done after", "agents.done_after_s", 30, [0, 10, 30, 60, 120, 300], "s"),
                toggle("Wenn auf mich gewartet wird", "When it needs me", "agents.waits"),
                toggle("Ton", "Sound", "agents.sound", false),
            ]),
        ]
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
                Row(t("Diese Mac-Version", "This Mac version")) {
                    Link("GitHub", destination: URL(string: "https://github.com/keks-maker/brimsy-mac")!)
                },
                Row(t("Original: Brimsy für Windows von LucasDelcloo", "Original: Brimsy for Windows by LucasDelcloo"),
                    hint: t("Aufbauend auf Notchi von NiAlCa. MIT-Lizenz.", "Based on Notchi by NiAlCa. MIT licence.")) {
                    Link("GitHub", destination: URL(string: "https://github.com/LucasDelcloo/brimsy")!)
                },
            ]),
        ] + updateCards() + [
            Card(title: t("Lizenzen", "Licences"), rows: [
                file("Brimsy (MIT)", "LICENSE", nil),
                file(t("Enthaltene Bibliotheken", "Bundled libraries"), "THIRD-PARTY-LICENSES", "txt"),
                file("mediaremote-adapter (BSD-3-Clause)", "mediaremote-adapter-LICENSE", "txt"),
                file("Sparkle (MIT)", "LICENSE-Sparkle", "txt"),
                file("SwiftTerm (MIT)", "LICENSE-SwiftTerm", "txt"),
            ]),
        ]
    }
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
        return [Card(rows: rows)]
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
