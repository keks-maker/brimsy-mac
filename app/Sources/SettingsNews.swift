import AppKit
import SwiftUI

/// "Was ist neu": vier farbige Kacheln, darunter Neu, Geändert und Behoben als
/// kurze Zeilen (`news.rs` der Vorlage). Genannt wird nur, was es auf dem Mac
/// gibt; was eine Einstellung hat, führt dorthin.
enum News {
    /// Die Brimsy-Version, von der die Seite spricht. Ein Test schlägt fehl,
    /// wenn die der Vorlage steigt, ohne dass die Seite durchgesehen wurde.
    static let version = "0.11.0"
    static let changelog = URL(string: "https://github.com/LucasDelcloo/brimsy/blob/main/CHANGELOG.md")!

    struct Words {
        var de: String
        var en: String
        init(_ de: String, _ en: String) {
            self.de = de
            self.en = en
        }
    }

    /// Ein Teil der Einstellungen, und darin die Zeile mit diesem Titel.
    struct Target {
        var part: String
        var row: Words?
        init(_ part: String, _ row: Words? = nil) {
            self.part = part
            self.row = row
        }
    }

    struct Tile {
        var icon: String
        var tint: Color
        var title: Words
        var sub: Words
        var to: Target
    }

    struct Item {
        var icon: String
        var text: Words
        var to: Target?
    }

    static let character = Words("Charakter", "Character")

    static let tiles = [
        Tile(icon: "face.smiling", tint: .orange,
             title: Words("Deine Figur spielt es vor", "Your mascot acts it out"),
             sub: Words("Ein Controller, ein Wecker, eine Schlafmaske oder ein Kaffee, je nachdem, was passiert. Und sechs neue Figuren.",
                        "A controller, an alarm clock, a sleep mask or a coffee, whatever happens. And six new mascots."),
             to: Target("mascot", character)),
        Tile(icon: "person.3", tint: .blue,
             title: Words("Jede Session hat ihre Figur", "Every session has its figure"),
             sub: Words("Mehrere Sessions eines KI-Helfers haben je eine Karte, eine Figur und einen Namen.",
                        "Several sessions of one AI helper each have a card, a figure and a name."),
             to: Target("links")),
        Tile(icon: "magnifyingglass", tint: .purple,
             title: Words("In Kopiertem suchen", "Search in what you copied"),
             sub: Words("Mit der Lupe auf der Seite Zwischenablage. Enter kopiert den ersten Treffer.",
                        "With the magnifier on the Clipboard page. Enter copies the first result."),
             to: Target("order", Words("Kopien mitlesen", "Read what you copy"))),
        Tile(icon: "timer", tint: .green,
             title: Words("Timer und Stoppuhr", "Timer and stopwatch"),
             sub: Words("Auf der Pomodoro-Seite, und neben der Uhrzeit, während sie laufen.",
                        "On the Pomodoro page, and beside the clock while they run."),
             to: Target("pomodoro")),
    ]

    static let new = [
        Item(icon: "text.viewfinder", text: Words("Text aus einem Bild kopieren", "Copy the text out of a picture"),
             to: Target("order", Words("Kopien mitlesen", "Read what you copy"))),
        Item(icon: "doc.zipper", text: Words("Dateien in der Ablage zippen", "Zip files on the Shelf"),
             to: Target("order")),
        Item(icon: "terminal", text: Words("Eigene Werkzeuge zeigen ihren Fortschritt", "Your own tools show how far they are"),
             to: Target("links", Words("Eigenes Werkzeug hinzufügen", "Add your own tool"))),
        Item(icon: "moon", text: Words("Du wählst, was „Nicht stören“ wegbleiben lässt", "You choose what Do not disturb keeps away"),
             to: Target("notices", Words("Nicht stören", "Do not disturb"))),
        Item(icon: "calendar", text: Words("Ein Klick auf Datum und Uhrzeit öffnet den Kalender",
                                           "A click on date and time opens the calendar"),
             to: Target("todo", Words("Termine aus dem Kalender zeigen", "Show calendar events"))),
        Item(icon: "video", text: Words("Die Figur bemerkt, wenn Kamera oder Mikrofon angehen",
                                        "The mascot notices the camera or microphone going on"),
             to: Target("mascot", Words("Bemerkt Kamera und Mikrofon", "Notices the camera and microphone"))),
    ]

    static let changed = [
        Item(icon: "tray", text: Words("Ablage: ein Klick wählt aus, ein Doppelklick öffnet",
                                       "Shelf: one click selects, a double click opens"),
             to: Target("order")),
        Item(icon: "doc.on.doc", text: Words("Zeiger auf kopiertem Text zeigt ihn ganz", "Rest the pointer on a copied text to read it all"),
             to: Target("order", Words("Kopien mitlesen", "Read what you copy"))),
        Item(icon: "speaker.wave.2", text: Words("Lautstärke zeigt sich auch bei „Nicht stören“",
                                                 "Volume shows with Do not disturb on too"),
             to: Target("notices", Words("Nicht stören", "Do not disturb"))),
        Item(icon: "laptopcomputer", text: Words("Der Ladehinweis zeigt einen Laptop", "The charger notice shows a laptop")),
        Item(icon: "circle.lefthalf.filled", text: Words("Rex-Terminals haben die Farben von Rex, hell und dunkel",
                                                         "Rex terminals have the colours of Rex, light and dark"),
             to: Target("links", Words("Terminals aus Rex anzeigen und bedienen", "Show and use Rex terminals"))),
    ]

    static let fixed = [
        Item(icon: "terminal", text: Words("Ein fertiges Werkzeug wirkt nicht mehr beschäftigt",
                                           "A tool that is done no longer looks busy")),
    ]

    static let lists = [(Words("Neu", "New"), new), (Words("Geändert", "Changed"), changed), (Words("Behoben", "Fixed"), fixed)]

    /// Alles, wohin die Seite führt.
    static var targets: [Target] { tiles.map(\.to) + lists.flatMap { $0.1.compactMap(\.to) } }
}

extension SettingsView {
    func t(_ words: News.Words) -> String { t(words.de, words.en) }

    /// Zur Einstellung selbst: der Teil, die Zeile kurz markiert.
    func go(_ to: News.Target) {
        query = ""
        mascotFor = nil
        let row = to.row.map { t($0) }
        // Die Zeilen unter "Charakter" gibt es nur aufgeklappt.
        if to.part == "mascot", let words = to.row, words.en != News.character.en { model.showsAntics = true }
        lit = row
        selected = to.part
        guard let row else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if lit == row { lit = nil }
        }
    }

    var news: some View {
        VStack(alignment: .leading, spacing: 14) {
            newsHead
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach([0, 2], id: \.self) { first in
                    GridRow {
                        newsTile(News.tiles[first])
                        newsTile(News.tiles[first + 1])
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $newsTab) {
                ForEach(News.lists.indices, id: \.self) { i in
                    Text("\(t(News.lists[i].0))  \(News.lists[i].1.count)").tag(i)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            let items = News.lists[newsTab].1
            VStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { i in
                    if i > 0 { Divider() }
                    newsLine(items[i])
                }
            }
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Alle Details", "All the details"))
                    Text(t("Jede Version, auf Englisch bei GitHub", "Every version, on GitHub"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 16)
                Link(t("Öffnen", "Open"), destination: News.changelog)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    /// Die Figur des Users im Partyhut, und die Version.
    private var newsHead: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black)
                if model.value("mascot", true) {
                    MascotImage(engine: model.bar.engine, kind: model.value("mascot_kind", "Bolitas"),
                                tint: model.value("mascot_tint", "Own"), state: 3, size: CGSize(width: 84, height: 52))
                } else {
                    Image(systemName: "sparkles").font(.title2).foregroundStyle(.white)
                }
            }
            .frame(width: 84, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text("Brimsy \(News.version)").font(.title3.weight(.semibold))
                Text(model.t("Was 0.9.3 bis {0} auf den Mac gebracht haben, das Wichtigste zuerst. Ein Klick führt zur Einstellung.",
                             "What 0.9.3 to {0} brought to the Mac, the main things first. A click takes you to the setting.",
                             News.version))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func newsTile(_ tile: News.Tile) -> some View {
        Button { go(tile.to) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: tile.icon).font(.title2).foregroundStyle(tile.tint).frame(height: 26)
                Text(t(tile.title)).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(t(tile.sub)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                placeName(tile.to).font(.callout.weight(.semibold))
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(tile.tint.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tile.tint.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Der Name des Teils, zu dem es geht.
    private func placeName(_ to: News.Target) -> some View {
        HStack(spacing: 5) {
            Text(parts.first { $0.id == to.part }?.title ?? "")
            Image(systemName: "chevron.right").font(.caption2.weight(.bold))
        }
    }

    @ViewBuilder private func newsLine(_ item: News.Item) -> some View {
        let line = HStack(spacing: 8) {
            Image(systemName: item.icon).frame(width: 22)
            Text(t(item.text)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if let to = item.to { placeName(to).foregroundStyle(.secondary).layoutPriority(1) }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        if let to = item.to {
            Button { go(to) } label: { line }.buttonStyle(.plain)
        } else {
            line
        }
    }
}
