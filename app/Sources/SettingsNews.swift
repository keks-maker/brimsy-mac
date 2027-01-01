import AppKit
import SwiftUI

/// "Was ist neu": vier farbige Kacheln, darunter Neu, Geändert und Behoben als
/// kurze Zeilen (`news.rs` der Vorlage). Genannt wird nur, was es auf dem Mac
/// gibt; was eine Einstellung hat, führt dorthin.
enum News {
    /// Die Brimsy-Version, von der die Seite spricht. Ein Test schlägt fehl,
    /// wenn die der Vorlage steigt, ohne dass die Seite durchgesehen wurde.
    static let version = "0.11.3"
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

    static let character = Words("Wobei das Maskottchen mitmacht", "Character")

    static let tiles = [
        Tile(icon: "music.note", tint: .purple,
             title: Words("Der laufende Song in der geschlossenen Notch", "Your song in the closed notch"),
             sub: Words("Cover, Titel und Interpret, solange er läuft. Steht ein Maskottchen daneben, etwa weil ein KI-Helfer arbeitet, bleiben nur Cover und Maskottchen.",
                        "The cover, the title and the artist while it plays. While a mascot stands beside them, for example because an AI helper is working, only the cover and the mascot stay."),
             to: Target("closed", Words("Laufender Song", "Song"))),
        Tile(icon: "face.smiling", tint: .orange,
             title: Words("Ihr Maskottchen spielt es vor", "Your mascot acts it out"),
             sub: Words("Ein Controller, ein Wecker, eine Schlafmaske oder ein Kaffee, je nachdem, was passiert. Und sechs neue Maskottchen.",
                        "A controller, an alarm clock, a sleep mask or a coffee, whatever happens. And six new mascots."),
             to: Target("mascot", character)),
        Tile(icon: "person.3", tint: .blue,
             title: Words("Jede Session hat ihr Maskottchen", "Every session has its figure"),
             sub: Words("Mehrere Sessions (laufende Gespräche) eines KI-Helfers haben je eine Karte, ein Maskottchen und einen Namen.",
                        "Several sessions of one AI helper each have a card, a figure and a name."),
             to: Target("ai")),
        Tile(icon: "arrow.up.forward.square", tint: .green,
             title: Words("Direkt zu Ihrem KI-Helfer", "Straight to your AI helper"),
             sub: Words("Klicken Sie auf sein Maskottchen, während er arbeitet, und sein Fenster geht auf.",
                        "Click its mascot while it works, and its window opens."),
             to: Target("ai")),
    ]

    static let new = [
        Item(icon: "folder", text: Words("Wenn Sie eine Datei ziehen, kommt die Notch hervor und nimmt sie auf",
                                         "Drag a file and the notch comes to catch it"),
             to: Target("shelf", Words("Ablageplatz beim Ziehen zeigen", "Show where to drop"))),
        Item(icon: "timer", text: Words("Eine Minute mehr, wenn ein Timer endet", "One more minute when a timer ends"),
             to: Target("pomodoro")),
        Item(icon: "character.bubble", text: Words("Chinesisch (vereinfacht)", "Chinese (Simplified)"),
             to: Target("general", Words("Sprache", "Language"))),
        Item(icon: "face.smiling", text: Words("Eine einzelne Animation Ihres Maskottchens abschalten", "Switch off one animation of your mascot"),
             to: Target("mascot", character)),
        Item(icon: "timer", text: Words("Timer und Stoppuhr", "Timer and stopwatch"),
             to: Target("pomodoro")),
        Item(icon: "magnifyingglass", text: Words("In Kopiertem suchen", "Search in what you copied"),
             to: Target("clipboard", Words("Kopiertes merken", "Read what you copy"))),
        Item(icon: "text.viewfinder", text: Words("Text aus einem Bild kopieren", "Copy the text out of a picture"),
             to: Target("clipboard", Words("Kopiertes merken", "Read what you copy"))),
        Item(icon: "mic.slash", text: Words("Mikrofon per Taste stummschalten", "Mute the microphone with a key"),
             to: Target("shortcuts", Words("Mikrofon stummschalten", "Mute microphone"))),
        Item(icon: "display.2", text: Words("Die Notch kann Ihnen auf den anderen Bildschirm folgen",
                                           "The notch can follow you to another display"),
             to: Target("general", Words("Bildschirm für die Notch", "The notch is on"))),
        Item(icon: "calendar.badge.plus", text: Words("Eigene Kalender per iCal-Adresse", "Your own calendars by iCal address"),
             to: Target("calendar")),
        Item(icon: "clock.badge", text: Words("Eine Meldung vor dem Termin", "A notice before an appointment"),
             to: Target("calendar", Words("Vor Terminen erinnern", "Before an appointment"))),
        Item(icon: "gauge.with.needle", text: Words("Eine Meldung, wenn ein KI-Helfer ans Limit kommt", "A notice when a helper is nearly full"),
             to: Target("ai")),
        Item(icon: "doc.zipper", text: Words("Dateien in der Ablage zippen", "Zip files on the Shelf"),
             to: Target("shelf")),
        Item(icon: "rectangle.2.swap", text: Words("Zwischen Playern wechseln, auf der Seite Musik",
                                                  "Switch between players on the Music page")),
        Item(icon: "terminal", text: Words("Eigene Werkzeuge zeigen ihren Fortschritt", "Your own tools show how far they are"),
             to: Target("ai", Words("Eigenes Werkzeug hinzufügen", "Add your own tool"))),
        Item(icon: "square.and.arrow.down", text: Words("Einstellungen in eine Datei sichern und laden",
                                                        "Save your settings to a file and load them"),
             to: Target("general", Words("Einstellungsdatei", "Settings file"))),
        Item(icon: "info.circle", text: Words("Eine Tour in der echten Notch", "A tour in the real notch"),
             to: Target("about", Words("Rundgang", "Take the tour"))),
        Item(icon: "camera", text: Words("Bildschirmfotos in der Notch zeigen", "A photo of every snip"),
             to: Target("mac", Words("Bildschirmfotos in der Notch zeigen", "A photo of every snip"))),
        Item(icon: "eye.slash", text: Words("Die geschlossene Notch kann ganz verschwinden",
                                            "The closed notch can be hidden completely"),
             to: Target("closed", Words("Form", "Shape"))),
        Item(icon: "moon", text: Words("Sie wählen, was „Nicht stören“ wegbleiben lässt", "You choose what Do not disturb keeps away"),
             to: Target("notices", Words("Nicht stören", "Do not disturb"))),
        Item(icon: "calendar", text: Words("Ein Klick auf Datum und Uhrzeit öffnet den Kalender",
                                           "A click on date and time opens the calendar"),
             to: Target("calendar", Words("Termine aus dem Kalender zeigen", "Show calendar events"))),
        Item(icon: "video", text: Words("Das Maskottchen bemerkt, wenn Kamera oder Mikrofon angehen",
                                        "The mascot notices the camera or microphone going on"),
             to: Target("mascot", Words("Bemerkt Kamera und Mikrofon", "Notices the camera and microphone"))),
    ]

    static let changed = [
        Item(icon: "tray", text: Words("Ablage: ein Klick wählt aus, ein Doppelklick öffnet",
                                       "Shelf: one click selects, a double click opens"),
             to: Target("shelf")),
        Item(icon: "doc.on.doc", text: Words("Maus auf kopiertem Text zeigt ihn ganz", "Rest the pointer on a copied text to read it all"),
             to: Target("clipboard", Words("Kopiertes merken", "Read what you copy"))),
        Item(icon: "speaker.wave.2", text: Words("Lautstärke zeigt sich auch bei „Nicht stören“",
                                                 "Volume shows with Do not disturb on too"),
             to: Target("notices", Words("Nicht stören", "Do not disturb"))),
        Item(icon: "laptopcomputer", text: Words("Der Ladehinweis zeigt einen Laptop", "The charger notice shows a laptop")),
        Item(icon: "circle.lefthalf.filled", text: Words("Rex-Terminals haben die Farben von Rex, hell und dunkel",
                                                         "Rex terminals have the colours of Rex, light and dark"),
             to: Target("ai", Words("Terminals aus Rex anzeigen und bedienen", "Show and use Rex terminals"))),
        Item(icon: "timer", text: Words("Eine ruhigere Pomodoro-Seite", "A calmer Pomodoro page"),
             to: Target("pomodoro")),
        Item(icon: "music.note", text: Words("Die Musikseite öffnet Ihren Player", "The Music page opens your player")),
    ]

    static let fixed = [
        Item(icon: "wifi.slash", text: Words("„Kein Internet“ und „Wieder online“ warten, bis die Notch frei ist",
                                             "No internet and Back online wait while the notch is busy")),
        Item(icon: "arrow.left.and.right", text: Words("Kurze Meldungen sind nur so breit wie ihr Inhalt",
                                                       "Short notices are only as wide as what they say")),
        Item(icon: "tray", text: Words("Die Ablage gleitet beim Scrollen mit dem Trackpad",
                                       "The Shelf glides when you scroll it on a trackpad")),
        Item(icon: "arrow.down.circle", text: Words("Ein fertiger Download wird gezeigt, sobald die Notch frei ist",
                                                    "A finished download shows as soon as the notch is free")),
        Item(icon: "sparkles", text: Words("Die Symbole der Programme sind scharf", "The icons of apps are sharp")),
        Item(icon: "music.note", text: Words("Bei zwei Playern erscheint der zuletzt gestartete",
                                             "With two players open, the latest one shows")),
        Item(icon: "terminal", text: Words("Ein fertiges Werkzeug wirkt nicht mehr beschäftigt",
                                           "A tool that is done no longer looks busy")),
        Item(icon: "calendar", text: Words("Ein Termin in zwei Kalendern steht nur einmal da",
                                           "An event in two calendars shows once")),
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
        // Die Zeilen unter "Wobei das Maskottchen mitmacht" gibt es nur aufgeklappt.
        if to.part == "mascot", let words = to.row, words.en != News.character.en { model.showsAntics = true }
        mark(to.part, row)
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
