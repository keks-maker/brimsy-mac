import AppKit
import Combine
import SwiftUI

/// Kennung, deutscher und englischer Name (Namen wie in den Tabellen der Vorlage).
let mascotKinds = [("Bolitas", "Bolitas", "Bolitas"), ("Michi", "Michi", "Michi"), ("Pixel", "Pixel", "Pixel"),
                   ("Buh", "Buh", "Boo"), ("Kero", "Kero", "Kero"), ("Ollie", "Ollie", "Ollie"), ("Nimbi", "Nimbi", "Nimbi"),
                   ("Puas", "Piks", "Spike"), ("Pinza", "Zwicki", "Pinchy"), ("Bibi", "Bibi", "Bibi")]
let mascotTints = [("Own", "Eigene", "Own"), ("White", "Weiß", "White"), ("Orange", "Orange", "Orange"), ("Yellow", "Gelb", "Yellow"),
                   ("Green", "Grün", "Green"), ("Blue", "Blau", "Blue"), ("Purple", "Lila", "Purple"), ("Pink", "Rosa", "Pink")]

/// Eine Figur, wie die Brücke sie zeichnet.
struct MascotImage: View {
    let engine: Engine
    let kind: String
    let tint: String
    /// 0: in Ruhe; 3: froh mit Partyhut.
    var state: UInt32 = 0
    var size = CGSize(width: 170, height: 30)

    var body: some View {
        if let image = render() {
            Image(decorative: image, scale: 3).interpolation(.high)
        }
    }

    private func render() -> CGImage? {
        engine.preview(kind: kind, tint: tint, state: state, t: 0)
        return Renderer.image(engine.drawList(2), size: size, scale: 3)
    }
}

/// Eine Zeile; über ihren Titel und Hinweis findet sie die Suche.
struct Row: Identifiable {
    var title: String
    var hint = ""
    /// Was in der Ansicht selbst steht und die Suche finden soll.
    var keywords = ""
    /// Die Ansicht braucht die ganze Breite und bringt ihre Beschriftung mit.
    var wide = false
    var view: AnyView
    var id: String { title }

    init<V: View>(_ title: String, hint: String = "", keywords: String = "", wide: Bool = false, @ViewBuilder _ view: () -> V) {
        self.title = title
        self.hint = hint
        self.keywords = keywords
        self.wide = wide
        self.view = AnyView(view())
    }

    func matches(_ query: String) -> Bool { "\(title) \(hint) \(keywords)".localizedStandardContains(query) }
}

struct Card: Identifiable {
    var title = ""
    var rows: [Row]
    var id: String { title + (rows.first?.id ?? "") }
}

struct Part: Identifiable {
    var id: String
    var group: String
    var title: String
    var icon: String
    /// Was "Zurücksetzen" auf Werk bringt.
    var keys: [String] = []
    var cards: () -> [Card]
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State var selected: String
    @State var query = ""
    /// Die Seite "Figur" wählt die dieses Helfers statt der für alles.
    @State var mascotFor: String? = nil
    /// Der Stand vor dem Zurücksetzen, für "Rückgängig".
    @State private var undo: (part: String, settings: [String: Any], monitor: String)?
    /// Für die Bilder: alles auf einmal, ohne Rollbalken.
    var flat = false
    /// Für `--selftest`: diesen Sprung gleich nach dem Erscheinen gehen.
    var jump: News.Target? = nil
    /// Die Zeile, die nach einem Sprung kurz markiert ist.
    @State var lit: String? = nil
    /// Die gewählte Liste auf "Was ist neu".
    @State var newsTab = 0
    @FocusState private var searching: Bool

    var parts: [Part] { behaviour + appearance + pageParts + noticeParts + aiParts }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 210)
            Divider()
            if flat {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { scroll in
                    ScrollView { content.id("top") }
                        .onChange(of: selected) {
                            // Erst nach dem Aufbau der Seite gibt es die Zeile.
                            DispatchQueue.main.async {
                                if let lit { scroll.scrollTo(lit, anchor: .center) } else { scroll.scrollTo("top", anchor: .top) }
                            }
                        }
                }
            }
        }
        .frame(width: 780)
        .frame(minHeight: flat ? 620 : nil)
        .frame(height: flat ? nil : 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            Button("") { searching = true }.keyboardShortcut("f").hidden()
        }
        .onAppear { if let jump { go(jump) } }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.t("Suchen", "Search"), text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onExitCommand { query = "" }
                Text("⌘F").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .padding(.bottom, 6)
            let all = parts
            ForEach(all.indices, id: \.self) { i in
                if i == 0 || all[i - 1].group != all[i].group {
                    Text(all[i].group.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, i == 0 ? 0 : 7).padding(.leading, 8)
                }
                sidebarRow(all[i])
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    private func sidebarRow(_ p: Part) -> some View {
        let chosen = query.isEmpty && selected == p.id
        return Button {
            selected = p.id
            lit = nil
            query = ""
            mascotFor = nil
        } label: {
            HStack(spacing: 7) {
                Image(systemName: p.icon).frame(width: 18)
                Text(p.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(chosen ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 6).fill(chosen ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if query.isEmpty {
                let part = parts.first { $0.id == selected } ?? parts[0]
                HStack {
                    Text(part.title).font(.title2.weight(.semibold))
                    Spacer()
                    resetButton(part)
                }
                if part.id == "news" {
                    news
                } else {
                    ForEach(part.cards()) { card($0) }
                }
            } else {
                let found = search(query)
                if found.isEmpty {
                    Text(model.t("Nichts gefunden", "Nothing found")).foregroundStyle(.secondary)
                }
                ForEach(found, id: \.0.id) { part, cards in
                    Text(part.title).font(.headline)
                    ForEach(cards) { card($0) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func search(_ query: String) -> [(Part, [Card])] {
        parts.compactMap { part in
            let all = part.title.localizedStandardContains(query)
            let cards = part.cards().compactMap { c -> Card? in
                let rows = all || c.title.localizedStandardContains(query) ? c.rows : c.rows.filter { $0.matches(query) }
                return rows.isEmpty ? nil : Card(title: c.title, rows: rows)
            }
            return cards.isEmpty ? nil : (part, cards)
        }
    }

    private func card(_ c: Card) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !c.title.isEmpty {
                Text(c.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(c.rows.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Divider() }
                    rowView(row).padding(.vertical, 8)
                        .background {
                            RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(lit == row.id ? 0.25 : 0))
                                .padding(.horizontal, -6).padding(.vertical, 2)
                                .animation(.easeOut(duration: 0.4), value: lit)
                        }
                        .id(row.id)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        if row.wide {
            row.view.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                    if !row.hint.isEmpty {
                        Text(row.hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 16)
                row.view
            }
        }
    }

    // MARK: Zurücksetzen

    func changed(_ part: Part) -> Bool {
        if part.id == "display" { return model.bar.prefs.monitor != "primary" }
        return part.keys.contains { key in
            let now = model.settings[key] as? NSObject, factory = model.defaults[key] as? NSObject
            return now != factory
        }
    }

    /// Auf der Figurenseite eines Helfers geht "Zurücksetzen" nur seine Figur an.
    var resetHelper: [String: Any]? {
        guard selected == "mascot", let id = mascotFor else { return nil }
        return model.helpers.first { $0["id"] as? String == id }
    }

    /// Die Figur eines Helfers wie in `before`; ohne: zurück auf Werk, also
    /// keine eigene. Die der anderen bleiben.
    func restoreHelperMascot(_ id: String, like before: [String: Any] = [:]) {
        let from = HelperMascot.settings(model.settings, helper: id, like: before)
        model.send(["cmd": "reset", "keys": ["agent_mascots"], "from": from])
    }

    @ViewBuilder private func resetButton(_ part: Part) -> some View {
        if part.id == "mascot", let helper = resetHelper, let id = helper["id"] as? String {
            if let undo, undo.part == "mascot:" + id {
                Button(model.t("Rückgängig", "Undo")) {
                    restoreHelperMascot(id, like: undo.settings)
                    self.undo = nil
                }
            } else if (helper["mascot"] as? [String: Any])?["on"] as? Bool == true {
                Button(model.t("Zurücksetzen", "Reset")) {
                    undo = ("mascot:" + id, model.settings, model.bar.prefs.monitor)
                    restoreHelperMascot(id)
                }
            }
        } else if let undo, undo.part == part.id {
            Button(model.t("Rückgängig", "Undo")) {
                model.send(["cmd": "reset", "keys": part.keys, "from": undo.settings])
                if part.id == "display" { model.monitor.wrappedValue = undo.monitor }
                self.undo = nil
            }
        } else if changed(part) {
            Button(model.t("Zurücksetzen", "Reset")) {
                undo = (part.id, model.settings, model.bar.prefs.monitor)
                model.send(["cmd": "reset", "keys": part.keys])
                if part.id == "display" { model.monitor.wrappedValue = "primary" }
            }
        }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model: SettingsModel
    private var watch: AnyCancellable?
    /// Die Sprache hat gewechselt (auch das Menü "Bearbeiten" betrifft das).
    var languageChanged: () -> Void = {}

    init(model: SettingsModel) {
        self.model = model
        super.init()
        watch = model.$state.map { $0["lang"] as? String }.removeDuplicates().dropFirst()
            // Erst danach steht der neue Stand im Modell.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.window?.title = model.t("Brimsy-Einstellungen", "Brimsy Settings")
                self?.languageChanged()
            }
    }

    /// `page` wie `Frame.open_settings`: 2 KI-Helfer, 3 „Was ist neu“.
    func show(_ page: Int) {
        model.reload()
        if window == nil || page > 1 {
            let part = page == 2 ? "links" : page == 3 ? "news" : "behaviour"
            let view = NSHostingController(rootView: SettingsView(model: model, selected: part))
            if let window {
                window.contentViewController = view
            } else {
                let w = NSWindow(contentViewController: view)
                w.styleMask = [.titled, .closable, .miniaturizable]
                w.title = model.t("Brimsy-Einstellungen", "Brimsy Settings")
                w.isReleasedWhenClosed = false
                w.delegate = self
                w.center()
                window = w
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Was sich an der Notch oder in den Systemeinstellungen geändert hat.
    func windowDidBecomeKey(_ notification: Notification) {
        model.reload()
        model.bar.rescan()
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
    }
}
