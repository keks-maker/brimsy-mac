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
    var size = CGSize(width: 170, height: 30)

    var body: some View {
        if let image = render() {
            Image(decorative: image, scale: 3).interpolation(.high)
        }
    }

    private func render() -> CGImage? {
        engine.preview(kind: kind, tint: tint, state: 0, t: 0)
        return Renderer.image(engine.drawList(2), size: size, scale: 3)
    }
}

/// Eine Zeile; über ihren Titel und Hinweis findet sie die Suche.
struct Row: Identifiable {
    var title: String
    var hint = ""
    /// Die Ansicht braucht die ganze Breite und bringt ihre Beschriftung mit.
    var wide = false
    var view: AnyView
    var id: String { title }

    init<V: View>(_ title: String, hint: String = "", wide: Bool = false, @ViewBuilder _ view: () -> V) {
        self.title = title
        self.hint = hint
        self.wide = wide
        self.view = AnyView(view())
    }

    func matches(_ query: String) -> Bool { "\(title) \(hint)".localizedStandardContains(query) }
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
    /// Der Stand vor dem Zurücksetzen, für "Rückgängig".
    @State private var undo: (part: String, settings: [String: Any], monitor: String)?
    /// Für die Bilder: alles auf einmal, ohne Rollbalken.
    var flat = false
    @FocusState private var searching: Bool

    var parts: [Part] { behaviour + appearance + pageParts + noticeParts + aiParts }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 210)
            Divider()
            if flat {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView { content }
            }
        }
        .frame(width: 780)
        .frame(minHeight: flat ? 620 : nil)
        .frame(height: flat ? nil : 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            Button("") { searching = true }.keyboardShortcut("f").hidden()
        }
    }

    private var sidebar: some View {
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
            query = ""
        } label: {
            HStack(spacing: 7) {
                Image(systemName: p.icon).frame(width: 18)
                Text(p.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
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
                ForEach(part.cards()) { card($0) }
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

    @ViewBuilder private func resetButton(_ part: Part) -> some View {
        if let undo, undo.part == part.id {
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

    init(model: SettingsModel) { self.model = model }

    func show(agents: Bool) {
        model.reload()
        if window == nil || agents {
            let view = NSHostingController(rootView: SettingsView(model: model, selected: agents ? "links" : "behaviour"))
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
