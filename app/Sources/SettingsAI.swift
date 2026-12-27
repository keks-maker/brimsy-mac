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
            Part(id: "links", group: group, title: t("Verbindungen", "Connections"), icon: "link", cards: linkCards),
            Part(id: "agent_page", group: group, title: t("Agenten-Seite", "Agents page"), icon: "cpu",
                 keys: ["agent_page", "claude_limits"], cards: agentPageCards),
            Part(id: "agents", group: group, title: t("Agenten-Meldungen", "Agent notices"), icon: "bubble.left",
                 keys: ["agents"], cards: agentCards),
            Part(id: "about", group: "Brimsy", title: t("Über", "About"), icon: "info.circle", cards: aboutCards),
        ]
    }

    private func linkCards() -> [Card] {
        let own = Binding<Bool>(get: { model.state["per_session"] as? Bool ?? false },
                                set: { model.send(["cmd": "per_session", "on": $0]) })
        let rex = Binding<Bool>(get: { model.state["rex"] as? Bool ?? false },
                                set: { model.send(["cmd": "rex", "on": $0]) })
        let done = Binding<Bool>(get: { model.state["keep_done"] as? Bool ?? false },
                                 set: { model.send(["cmd": "keep_done", "on": $0]) })
        var cards: [Card] = [Card(rows: [
            switchRow(t("Jede Session eine eigene Figur", "A different mascot for each session"),
                      hint: t("Läuft ein Helfer mehrfach, bekommt jede weitere Session die nächste Figur.",
                              "When a helper runs more than once, each further session gets the next mascot."), own),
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
                Button("Test") { model.send(["cmd": "test_notice", "id": id]) }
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
        let mascot = h["mascot"] as? [String: Any]
        let own = mascot?["on"] as? Bool ?? false
        let set = { (on: Bool, kind: String?, tint: String?) in
            var c: [String: Any] = ["cmd": "agent_mascot", "helper": id, "on": on]
            if let kind { c["kind"] = kind }
            if let tint { c["tint"] = tint }
            model.send(c)
        }
        return Row(name, wide: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name)
                    if !found { Text(t("nicht gefunden", "not found")).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Toggle("", isOn: Binding(get: { linked }, set: { model.send(["cmd": "link", "helper": id, "on": $0]) }))
                        .labelsHidden().toggleStyle(.switch).disabled(!found && !linked)
                }
                if linked {
                    HStack {
                        Toggle(t("Eigene Figur", "Own mascot"), isOn: Binding(get: { own }, set: { set($0, nil, nil) }))
                        if own {
                            Picker("", selection: Binding(get: { mascot?["kind"] as? String ?? "Bolitas" }, set: { set(true, $0, nil) })) {
                                ForEach(mascotKinds, id: \.0) { Text($0.1).tag($0.0) }
                            }.labelsHidden().fixedSize()
                            Picker("", selection: Binding(get: { mascot?["tint"] as? String ?? "Own" }, set: { set(true, nil, $0) })) {
                                ForEach(mascotTints, id: \.0) { Text(t($0.1, $0.2)).tag($0.0) }
                            }.labelsHidden().fixedSize()
                        }
                    }
                }
            }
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
                Row("Brimsy for Mac \(version)", wide: true) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Brimsy for Mac \(version)").font(.headline)
                            Text(t("Die Community-Version von Brimsy für den Mac. Sie aktualisiert sich nicht selbst.",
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
            Card(title: t("Lizenzen", "Licences"), rows: [
                file("Brimsy (MIT)", "LICENSE", nil),
                file(t("Enthaltene Bibliotheken", "Bundled libraries"), "THIRD-PARTY-LICENSES", "txt"),
                file("mediaremote-adapter (BSD-3-Clause)", "mediaremote-adapter-LICENSE", "txt"),
            ]),
        ]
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
