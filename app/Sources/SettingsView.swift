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
    /// Die längere Erklärung des Originals, per Info-Knopf aufgeklappt.
    var more = ""
    /// Gibt es nur auf dem Mac.
    var mac = false
    /// Die Ansicht braucht die ganze Breite und bringt ihre Beschriftung mit.
    var wide = false
    /// Ausgegraut, weil ohne Wirkung.
    var off = false
    /// Alles, was das Bedienelement zeigt. Ist es gesetzt und bleibt gleich,
    /// wird die Zeile nicht neu aufgebaut (sonst füllt jeder Schalter im Fenster
    /// alle Auswahlmenüs neu, und das ruckelt).
    var stamp: [AnyHashable]? = nil
    /// Gehört zur Zeile darüber und steht eingerückt.
    var indent = false
    /// Klappt auf der Seite auf, was die Zeile verdeckt (nach einem Sprung).
    var reveal: (() -> Void)? = nil
    /// Symbol vor dem Titel einer Zeile, die eine Unterseite öffnet.
    var icon = ""
    /// Die Unterseite, die ein Klick auf die Zeile öffnet.
    var opens: String? = nil
    var view: AnyView
    var id: String { title }

    init<V: View>(_ title: String, hint: String = "", keywords: String = "", more: String = "", mac: Bool = false,
                  wide: Bool = false, @ViewBuilder _ view: () -> V) {
        self.title = title
        self.hint = hint
        self.keywords = keywords
        self.more = more
        self.mac = mac
        self.wide = wide
        self.view = AnyView(view())
    }

    func matches(_ query: String) -> Bool { "\(title) \(hint) \(keywords) \(more)".localizedStandardContains(query) }
}

struct Card: Identifiable {
    var title = ""
    var rows: [Row]
    /// Frühere Namen, unter denen die Suche diese Karte weiter findet.
    var formerly = ""
    var id: String { title + (rows.first?.id ?? "") }
}

struct Part: Identifiable {
    var id: String
    var title: String
    var icon: String
    /// Was "Zurücksetzen" auf Werk bringt. "a.b" ist nur diese Stelle eines
    /// größeren Wertes; der Eintrag mit "a" lässt sie dann aus.
    var keys: [String] = []
    /// Eine Unterseite dieses Eintrags: sie steht nicht in der Seitenleiste.
    var parent: String? = nil
    /// Die Seite der Notch, die hier eingestellt wird (Schlüssel in `pages`).
    var page: String? = nil
    /// Frühere Namen, unter denen die Suche den Eintrag weiter findet.
    var formerly = ""
    var cards: () -> [Card]
}

/// Baut seinen Inhalt nur neu, wenn sich `key` ändert.
struct Unchanged<Content: View>: View, Equatable {
    let key: [AnyHashable]
    @ViewBuilder let content: () -> Content
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}

struct SettingsView: View {
    static let width: CGFloat = 780
    static let height: CGFloat = 620
    static let minHeight: CGFloat = 480

    /// So hoch wird das Fenster beim Öffnen: die übliche Höhe und die ganze
    /// Leiste, wenn der Bildschirm das hergibt.
    static func openHeight(sidebar: CGFloat, room: CGFloat) -> CGFloat { max(minHeight, min(max(sidebar, height), room)) }

    /// Die Höhe der Leiste samt Suchfeld, ohne Rollen.
    var sidebarHeight: CGFloat {
        var all = self
        all.flat = true
        return NSHostingView(rootView: all.sidebar.frame(width: 210)).fittingSize.height
    }

    @ObservedObject var model: SettingsModel
    /// Die Stilbilder richten sich nach Hell oder Dunkel des Macs.
    @Environment(\.colorScheme) private var scheme
    @State var selected: String
    @State var query = ""
    /// Wonach `search` gerade sucht: dann baut auch Zugeklapptes seine Zeilen.
    private var looksFor = ""
    var looking: Bool { !query.isEmpty || !looksFor.isEmpty }
    /// Zählt die Sprünge: auch auf derselben Seite rollt es zur Zeile.
    @State private var jumps = 0
    /// Die Seite "Figur" wählt die dieses Helfers statt der für alles.
    @State var mascotFor: String? = nil
    /// Der Stand vor dem Zurücksetzen, für "Rückgängig".
    @State private var undo = ResetState()
    /// Für die Bilder: alles auf einmal, ohne Rollbalken.
    var flat = false
    /// Für `--selftest`: diesen Sprung gleich nach dem Erscheinen gehen.
    var jump: News.Target? = nil
    /// Für die Bilder: alle längeren Erklärungen offen.
    var showsMore = false
    /// Die Zeile, die nach einem Sprung kurz markiert ist.
    @State var lit: String? = nil
    /// Die gewählte Liste auf "Was ist neu".
    @State var newsTab = 0
    /// Die Zeilen, deren längere Erklärung offen ist.
    @State private var told: Set<String> = []
    @FocusState private var searching: Bool

    /// Die Einträge der Seitenleiste in ihrer Reihenfolge, dazwischen die Unterseiten.
    var parts: [Part] { appearance + pageParts + noticeParts + [aiPart, shortcutsPart] + aboutParts }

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
                        .onChange(of: jumps) {
                            DispatchQueue.main.async { if let lit { scroll.scrollTo(lit, anchor: .center) } }
                        }
                }
            }
        }
        .frame(width: Self.width)
        .frame(minHeight: flat ? Self.height : Self.minHeight, idealHeight: flat ? nil : Self.height,
               maxHeight: flat ? nil : .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            Button("") { searching = true }.keyboardShortcut("f").hidden()
        }
        .onAppear { if let jump { go(jump) } }
    }

    /// Alle Einträge stehen immer da; nur sie rollen, die Suche bleibt oben.
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField.padding([.horizontal, .top], 10).padding(.bottom, 6)
            if flat {
                sidebarList
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { scroll in
                    ScrollView { sidebarList }
                        // Ohne Anker rollt es nur, wenn die Seite nicht zu sehen ist.
                        .onChange(of: selected) { DispatchQueue.main.async { scroll.scrollTo(listed(selected)) } }
                        .onAppear { DispatchQueue.main.async { scroll.scrollTo(listed(selected)) } }
                }
            }
        }
    }

    private var searchField: some View {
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
    }

    var sidebarList: some View {
        VStack(alignment: .leading, spacing: 4) {
            let all = parts.filter { $0.parent == nil }
            let shown = listed(selected)
            ForEach(all) { sidebarRow($0, shown).id($0.id) }
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    /// Der Eintrag der Seitenleiste, unter dem `id` steht.
    func listed(_ id: String) -> String { parts.first { $0.id == id }?.parent ?? id }

    func choose(_ id: String) {
        selected = id
        lit = nil
        query = ""
        mascotFor = nil
    }

    private func sidebarRow(_ p: Part, _ shown: String) -> some View {
        let chosen = query.isEmpty && shown == p.id
        return Button { choose(p.id) } label: {
            HStack(spacing: 7) {
                Image(systemName: p.icon).frame(width: 18)
                Text(p.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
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
                if let up = parts.first(where: { $0.id == part.parent }) { backButton(up) }
                HStack {
                    Text(part.title).font(.title2.weight(.semibold))
                    Spacer()
                    resetButton(part)
                }
                if let page = part.page, !model.value("pages." + page, page != "devices") { offNote(page) }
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
                // Ein Buchstabe trifft fast alles: gebaut wird nur, was zu sehen ist.
                if flat {
                    hits(found)
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) { hits(found) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func backButton(_ up: Part) -> some View {
        Button { choose(up.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.caption.weight(.bold)).accessibilityHidden(true)
                Text(up.title)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    /// Oben auf der Unterseite einer ausgeschalteten Seite: der Schalter steht in der Liste.
    private func offNote(_ page: String) -> some View {
        HStack {
            Text(t("Diese Seite ist ausgeschaltet.", "This page is off."))
            Spacer(minLength: 16)
            Button(t("Zur Liste der Seiten", "Go to the list of pages")) { mark("pages", pageName(page)) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.18)))
    }

    private func hits(_ found: [(Part, [Card])]) -> some View {
        ForEach(found, id: \.0.id) { part, cards in
            Button { jump(to: part.id, cards.first?.rows.first) } label: {
                HStack(spacing: 5) {
                    Text(part.title).font(.headline)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(cards) { card($0, of: part.id) }
        }
    }

    func search(_ query: String) -> [(Part, [Card])] {
        var view = self
        view.looksFor = query
        return view.parts.compactMap { part in
            let all = part.title.localizedStandardContains(query) || part.formerly.localizedStandardContains(query)
            let cards = part.cards().compactMap { c -> Card? in
                let named = c.title.localizedStandardContains(query) || c.formerly.localizedStandardContains(query)
                let rows = all || named ? c.rows : c.rows.filter { $0.matches(query) }
                return rows.isEmpty ? nil : Card(title: c.title, rows: rows)
            }
            return cards.isEmpty ? nil : (part, cards)
        }
    }

    /// Von einem Treffer auf seine Seite: aufgeklappt, hingerollt, markiert.
    func jump(to part: String, _ row: Row?) {
        row?.reveal?()
        query = ""
        mark(part, row?.id)
    }

    /// Zeigt den Teil und markiert die Zeile mit diesem Titel kurz.
    func mark(_ part: String, _ row: String?) {
        lit = row
        selected = part
        jumps += 1
        guard let row else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if lit == row { lit = nil }
        }
    }

    /// `of`: beim Suchen der Teil, zu dem jede Zeile führt.
    private func card(_ c: Card, of part: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !c.title.isEmpty {
                Text(c.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(c.rows.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Divider() }
                    HStack(spacing: 8) {
                        steadyRow(row)
                        if let part {
                            Button { jump(to: part, row) } label: { Image(systemName: "arrow.up.forward.square") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .help(model.t("Auf der Seite zeigen", "Show on its page"))
                                .accessibilityLabel(model.t("Auf der Seite zeigen", "Show on its page"))
                        }
                    }
                    .padding(.leading, row.indent ? 22 : 0)
                    .padding(.vertical, 8)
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

    /// Die Seite (samt Helfer) gehört zum Schlüssel: gleich benannte Zeilen
    /// zweier Seiten stellen Verschiedenes ein.
    @ViewBuilder private func steadyRow(_ row: Row) -> some View {
        if let stamp = row.stamp {
            let shown: [AnyHashable] = [selected, mascotFor, query.isEmpty, row.title, row.hint, row.more, row.mac, row.off,
                                        told.contains(row.id), flat && showsMore, model.lang, scheme]
            Unchanged(key: shown + stamp) { rowView(row) }.equatable()
        } else {
            rowView(row)
        }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        if let opens = row.opens {
            openingRow(row, opens)
        } else if row.wide {
            row.view.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(row.title).fixedSize(horizontal: false, vertical: true)
                        if row.mac {
                            Text(model.t("Nur Mac", "Mac only")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().stroke(Color.secondary.opacity(0.5)))
                                .fixedSize()
                        }
                        if !row.more.isEmpty {
                            Button { told.formSymmetricDifference([row.id]) } label: { Image(systemName: "info.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .accessibilityLabel(model.t("Mehr dazu", "More about this"))
                        }
                    }
                    if !row.hint.isEmpty {
                        Text(row.hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !row.more.isEmpty, told.contains(row.id) || flat && showsMore {
                        Text(row.more).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 16)
                row.view
            }
        }
    }

    /// Ein Klick auf die Zeile öffnet die Unterseite; Pfeile und Schalter dazwischen wirken für sich.
    private func openingRow(_ row: Row, _ part: String) -> some View {
        HStack(spacing: 10) {
            Button { choose(part) } label: {
                HStack(spacing: 10) {
                    Image(systemName: row.icon).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                        if !row.hint.isEmpty {
                            Text(row.hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 16)
                }
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            row.view
            // Für VoiceOver genügt der Knopf links.
            Button { choose(part) } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 14).contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
    }

    // MARK: Zurücksetzen

    func changed(_ part: Part) -> Bool {
        // Der Bildschirm der Notch ist eine Einstellung des Macs, kein Schlüssel.
        if part.id == "general", model.bar.prefs.monitor != "primary" { return true }
        return part.keys.contains { key in slice(key, of: model.settings) != slice(key, of: model.defaults) }
    }

    /// Die Stellen eines Wertes, die ein anderer Eintrag für sich hat.
    private func claimed(_ key: String) -> [String] {
        parts.flatMap(\.keys).compactMap { $0.hasPrefix(key + ".") ? String($0.dropFirst(key.count + 1)) : nil }
    }

    /// Was von `settings` unter `key` zu diesem Schlüssel gehört.
    private func slice(_ key: String, of settings: [String: Any]) -> NSObject? {
        let path = key.split(separator: ".").map(String.init)
        if path.count == 2 { return (settings[path[0]] as? [String: Any])?[path[1]] as? NSObject }
        guard var object = settings[key] as? [String: Any] else { return settings[key] as? NSObject }
        for sub in claimed(key) { object[sub] = nil }
        return object as NSDictionary
    }

    /// `keys` wie in `source`, ohne `source` wie ab Werk. Geteilte Werte setzt
    /// die Brücke nur ganz: dann steht hier, was dabei bleiben muss.
    func reset(_ keys: [String], like source: [String: Any]? = nil) {
        let split = keys.contains { $0.contains(".") || !claimed($0).isEmpty }
        var command: [String: Any] = ["cmd": "reset", "keys": keys]
        if let source { command["from"] = source }
        if split {
            let wanted = source ?? model.defaults
            var from = model.settings
            for key in keys {
                let path = key.split(separator: ".").map(String.init)
                let top = path[0]
                if path.count == 2 {
                    var object = from[top] as? [String: Any] ?? [:]
                    object[path[1]] = (wanted[top] as? [String: Any])?[path[1]]
                    from[top] = object
                } else if var object = wanted[top] as? [String: Any] {
                    for sub in claimed(top) { object[sub] = (from[top] as? [String: Any])?[sub] }
                    from[top] = object
                } else {
                    from[top] = wanted[top]
                }
            }
            command["keys"] = keys.map { String($0.prefix { $0 != "." }) }
            command["from"] = from
        }
        model.send(command)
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
        let helper = part.id == "mascot" ? resetHelper : nil
        let id = helper?["id"] as? String
        let key = id.map { "mascot:" + $0 } ?? part.id
        let dirty = helper.map { ($0["mascot"] as? [String: Any])?["on"] as? Bool == true } ?? changed(part)
        Group { resetOffer(part, key, id, dirty) }
            .onChange(of: dirty) { undo.changes(key, dirty) }
    }

    @ViewBuilder private func resetOffer(_ part: Part, _ key: String, _ id: String?, _ dirty: Bool) -> some View {
        switch undo.button(key, changed: dirty) {
        case .undo(let before, let monitor):
            Button(model.t("Rückgängig", "Undo")) {
                if let id {
                    restoreHelperMascot(id, like: before)
                } else {
                    reset(part.keys, like: before)
                    if part.id == "general" { model.monitor.wrappedValue = monitor }
                }
                undo = ResetState()
            }
        case .reset:
            Button(model.t("Zurücksetzen", "Reset")) {
                undo.keep(key, model.settings, model.bar.prefs.monitor)
                if let id {
                    restoreHelperMascot(id)
                } else {
                    reset(part.keys)
                    if part.id == "general" { model.monitor.wrappedValue = "primary" }
                }
            }
        case .none: EmptyView()
        }
    }
}

/// Die Einstellungen von vor dem Zurücksetzen, solange es ein Zurück gibt.
struct ResetState {
    enum Offer {
        case reset
        case undo([String: Any], monitor: String)
        case none
    }

    private var before: (part: String, settings: [String: Any], monitor: String)?

    mutating func keep(_ part: String, _ settings: [String: Any], _ monitor: String) {
        before = (part, settings, monitor)
    }

    /// Wurde nach dem Zurücksetzen etwas geändert, gibt es kein Zurück mehr.
    mutating func changes(_ part: String, _ changed: Bool) {
        if changed, before?.part == part { before = nil }
    }

    func button(_ part: String, changed: Bool) -> Offer {
        if !changed, let before, before.part == part { return .undo(before.settings, monitor: before.monitor) }
        return changed ? .reset : .none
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
        if model.fileStep != "busy" { model.fileStep = nil }
        if window == nil || page > 1 {
            let part = page == 2 ? "ai" : page == 3 ? "news" : "general"
            let view = NSHostingController(rootView: SettingsView(model: model, selected: part))
            // Sonst setzt die Ansicht die Fenstergröße selbst, auch beim Wechsel.
            view.sizingOptions = []
            if let window {
                let size = window.contentLayoutRect.size
                window.contentViewController = view
                window.setContentSize(size)
            } else {
                let w = NSWindow(contentViewController: view)
                w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                let room = (NSScreen.main?.visibleFrame.height ?? SettingsView.height)
                    - (w.frame.height - w.contentLayoutRect.height)
                w.setContentSize(NSSize(width: SettingsView.width, height: SettingsView.openHeight(
                    sidebar: view.rootView.sidebarHeight, room: room)))
                w.contentMinSize = NSSize(width: SettingsView.width, height: SettingsView.minHeight)
                w.contentMaxSize = NSSize(width: SettingsView.width, height: .greatestFiniteMagnitude)
                w.title = model.t("Brimsy-Einstellungen", "Brimsy Settings")
                w.isReleasedWhenClosed = false
                w.delegate = self
                // Sonst sieht bei aktivem Fenster niemand die eigene Maus:
                // weder der globale Beobachter noch der lokale (Rand, Folgen).
                w.acceptsMouseMovedEvents = true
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
