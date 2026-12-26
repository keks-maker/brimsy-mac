import AppKit
import SwiftUI

let mascotKinds = [("Bolitas", "Bolitas"), ("Michi", "Michi"), ("Pixel", "Pixel"), ("Buh", "Boo")]
let mascotTints = [("Own", "Eigene", "Own"), ("White", "Weiß", "White"), ("Orange", "Orange", "Orange"), ("Yellow", "Gelb", "Yellow"),
                   ("Green", "Grün", "Green"), ("Blue", "Blau", "Blue"), ("Purple", "Lila", "Purple"), ("Pink", "Rosa", "Pink")]

/// Eine Figur, wie die Brücke sie zeichnet.
struct MascotImage: View {
    let engine: Engine
    let kind: String
    let tint: String

    var body: some View {
        if let image = render() {
            Image(decorative: image, scale: 3).interpolation(.high)
        }
    }

    private func render() -> CGImage? {
        engine.preview(kind: kind, tint: tint, state: 0, t: 0)
        return Renderer.image(engine.drawList(2), size: CGSize(width: 170, height: 30), scale: 3)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State var tab: Int
    @State private var newTool = ""

    var body: some View {
        TabView(selection: $tab) {
            figure.tabItem { Text(model.t("Figur", "Mascot")) }.tag(0)
            place.tabItem { Text(model.t("Lage", "Position")) }.tag(1)
            helpers.tabItem { Text(model.t("KI-Helfer", "AI helpers")) }.tag(2)
            agents.tabItem { Text(model.t("Agenten-Seite", "Agents page")) }.tag(3)
            PagesSettings(model: model).tabItem { Text(model.t("Seiten", "Pages")) }.tag(4)
            NoticesSettings(model: model).tabItem { Text(model.t("Hinweise", "Notices")) }.tag(5)
        }
        .padding(16)
        .frame(width: 620, height: 640)
    }

    private var figure: some View {
        Form {
            Toggle(model.t("Figur zeigen", "Show the mascot"), isOn: model.binding("mascot", true) as Binding<Bool>)
            kindPicker
            tintPicker
            TextField(model.t("Name", "Name"), text: model.binding("mascot_name", "") as Binding<String>)
            moodPickers
            languagePicker
        }
        .formStyle(.grouped)
    }

    private var kind: Binding<String> { model.binding("mascot_kind", "Bolitas") }
    private var tint: Binding<String> { model.binding("mascot_tint", "Own") }

    private var kindPicker: some View {
        HStack(spacing: 4) {
            ForEach(mascotKinds, id: \.0) { (k: (String, String)) in kindButton(k) }
        }
    }

    private func kindButton(_ k: (String, String)) -> some View {
        let chosen: Color = kind.wrappedValue == k.0 ? .accentColor : .clear
        return Button { kind.wrappedValue = k.0 } label: {
            VStack(spacing: 2) {
                MascotImage(engine: model.bar.engine, kind: k.0, tint: tint.wrappedValue)
                    .frame(width: 110, height: 30).clipped()
                Text(k.1)
            }
            .padding(4)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private var tintPicker: some View {
        Picker(model.t("Farbe", "Color"), selection: tint) {
            ForEach(mascotTints, id: \.0) { (c: (String, String, String)) in Text(model.t(c.1, c.2)).tag(c.0) }
        }
    }

    @ViewBuilder private var moodPickers: some View {
        Picker(model.t("Lebhaftigkeit", "Liveliness"), selection: model.binding("mascot_mood", "Quiet") as Binding<String>) {
            Text(model.t("Ruhig", "Quiet")).tag("Quiet")
            Text("Normal").tag("Normal")
            Text(model.t("Verspielt", "Playful")).tag("Playful")
        }
        Picker(model.t("Ruht nach", "Rests after"), selection: model.binding("mascot_after_s", 90) as Binding<Int>) {
            ForEach([30, 90, 300], id: \.self) { (s: Int) in Text("\(s) s").tag(s) }
        }
    }

    private var languagePicker: some View {
        let chosen = Binding<String>(
            get: {
                let set: Bool = model.binding("language_chosen", false).wrappedValue
                return set ? model.binding("language", "En").wrappedValue : ""
            },
            set: { v in
                let patch: [String: Any] = v.isEmpty ? ["language_chosen": false] : ["language_chosen": true, "language": v]
                model.send(["cmd": "set", "settings": patch])
            })
        return Picker(model.t("Sprache", "Language"), selection: chosen) {
            Text("System").tag("")
            Text("Deutsch").tag("De")
            Text("English").tag("En")
        }
    }

    private var place: some View {
        Form {
            Picker("Monitor", selection: model.monitor) {
                Text(model.t("Hauptmonitor", "Main display")).tag("primary")
                ForEach(NSScreen.screens, id: \.uuid) { s in
                    Text("\(s.localizedName) (\(Int(s.frame.width))×\(Int(s.frame.height)))").tag(s.uuid)
                }
            }
            Text(model.t("Die Notch sitzt immer mittig oben auf diesem Monitor. Fehlt er, auf dem Hauptmonitor.",
                         "The notch always sits top centre on this display, or on the main display while it is missing."))
                .font(.callout).foregroundStyle(.secondary)
            Section(model.t("Menüleiste", "Menu bar")) {
                Text(model.t("Mit den Bedienungshilfen bleibt die Notch zugeklappt genau so schmal, dass sie keine Einträge verdeckt. Ohne sie höchstens 250 Punkte.",
                             "With accessibility access the closed notch stays narrow enough to cover no menu bar items. Without it, at most 250 points."))
                    .font(.callout)
                LabeledContent(model.trusted ? model.t("Erlaubt", "Allowed") : model.t("Nicht erlaubt", "Not allowed")) {
                    Button(model.t("Bedienungshilfen erlauben …", "Allow accessibility…")) { MenuBarWatch.askForTrust() }
                        .disabled(model.trusted)
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.reload()
            model.bar.rescan()
        }
    }

    private var helpers: some View {
        Form {
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            }
            Section(model.t("Verbinden trägt Hooks in die Datei des Helfers ein; vorher entsteht eine Sicherung.",
                            "Connecting adds hooks to the helper's file; a backup is made first.")) {
                ForEach(model.helpers, id: \.self.helperID) { h in helperRow(h) }
            }
            Section(model.t("Eigene Werkzeuge", "Your own tools")) {
                ForEach(model.custom, id: \.self.helperID) { c in
                    let id = c["id"] as? String ?? ""
                    HStack {
                        Toggle(c["name"] as? String ?? id, isOn: Binding(
                            get: { c["on"] as? Bool ?? false }, set: { model.send(["cmd": "custom_on", "id": id, "on": $0]) }))
                        Spacer()
                        Button(model.t("Befehl kopieren", "Copy command")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(c["command"] as? String ?? "", forType: .string)
                        }
                        Button("Test") { model.send(["cmd": "test_notice", "id": id]) }
                        Button(role: .destructive) { model.send(["cmd": "remove_custom", "id": id]) } label: { Image(systemName: "trash") }
                    }
                }
                HStack {
                    TextField(model.t("Name", "Name"), text: $newTool)
                    Button(model.t("Hinzufügen", "Add")) {
                        model.send(["cmd": "add_custom", "name": newTool])
                        newTool = ""
                    }.disabled(newTool.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.send(["cmd": "refresh"]) }
    }

    @ViewBuilder private func helperRow(_ h: [String: Any]) -> some View {
        let id = h["id"] as? String ?? ""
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
        VStack(alignment: .leading) {
            Toggle(isOn: Binding(get: { linked }, set: { model.send(["cmd": "link", "helper": id, "on": $0]) })) {
                Text(h["name"] as? String ?? id)
                if !found { Text(model.t("auf diesem Mac nicht gefunden", "not found on this Mac")) }
            }
            .disabled(!found && !linked)
            if linked {
                HStack {
                    Toggle(model.t("Eigene Figur", "Own mascot"), isOn: Binding(get: { own }, set: { set($0, nil, nil) }))
                    if own {
                        Picker("", selection: Binding(get: { mascot?["kind"] as? String ?? "Bolitas" }, set: { set(true, $0, nil) })) {
                            ForEach(mascotKinds, id: \.0) { Text($0.1).tag($0.0) }
                        }.labelsHidden()
                        Picker("", selection: Binding(get: { mascot?["tint"] as? String ?? "Own" }, set: { set(true, nil, $0) })) {
                            ForEach(mascotTints, id: \.0) { Text(model.t($0.1, $0.2)).tag($0.0) }
                        }.labelsHidden()
                    }
                }
            }
        }
    }

    private var agents: some View {
        Form {
            Section(model.t("Figuren", "Mascots")) {
                Picker(model.t("Figur ahmt nach", "Mascot plays along"), selection: model.binding("agents.show", "Glances")) {
                    Text(model.t("Nie", "Never")).tag("Never")
                    Text(model.t("Kurz bei jedem Schritt", "A glance at each step")).tag("Glances")
                    Text(model.t("Solange gearbeitet wird", "While working")).tag("Always")
                }
                Picker(model.t("Bei mehreren", "With several"), selection: model.binding("agents.several", "Together")) {
                    Text(model.t("Eine Figur je Helfer", "One mascot each")).tag("Together")
                    Text(model.t("Der zuletzt angesprochene", "The last one asked")).tag("Latest")
                }
            }
            Section(model.t("Auf der Seite", "On the page")) {
                Toggle(model.t("Kontext", "Context"), isOn: model.binding("agent_page.context", true))
                Toggle("Tokens", isOn: model.binding("agent_page.tokens", true))
                Toggle(model.t("Limits", "Limits"), isOn: model.binding("agent_page.limits", true))
                Toggle(model.t("Limits von Claude Code abfragen", "Ask Claude Code for its limits"), isOn: model.binding("claude_limits", false))
                Text(model.t("Startet `claude -p /usage` (kostet keine Tokens, geht ins Internet), nur bei offener Seite.",
                             "Runs `claude -p /usage` (no tokens, uses the network), only while the page is open."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section(model.t("Meldungen", "Notices")) {
                Toggle(model.t("Wenn fertig oder mit Fehler", "When done or failed"), isOn: model.binding("agents.done", true))
                Picker(model.t("Fertig erst melden ab", "Report done after"), selection: model.binding("agents.done_after_s", 30)) {
                    ForEach([0, 10, 30, 60, 120, 300], id: \.self) { Text("\($0) s").tag($0) }
                }
                Toggle(model.t("Wenn auf mich gewartet wird", "When it needs me"), isOn: model.binding("agents.waits", true))
                Toggle(model.t("Ton", "Sound"), isOn: model.binding("agents.sound", false))
            }
        }
        .formStyle(.grouped)
    }
}

private extension Dictionary where Key == String, Value == Any {
    var helperID: String { self["id"] as? String ?? "" }
}

final class SettingsWindow {
    private var window: NSWindow?
    private let model: SettingsModel

    init(model: SettingsModel) { self.model = model }

    func show(agents: Bool) {
        model.reload()
        if window == nil || agents {
            let view = NSHostingController(rootView: SettingsView(model: model, tab: agents ? 2 : 0))
            if let window {
                window.contentViewController = view
            } else {
                let w = NSWindow(contentViewController: view)
                w.styleMask = [.titled, .closable, .miniaturizable]
                w.title = "Brimsy"
                w.isReleasedWhenClosed = false
                w.center()
                window = w
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
