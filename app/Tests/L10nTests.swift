import XCTest

/// Jeder in der Oberfläche benutzte Text gibt es in allen sechs Sprachen.
final class L10nTests: XCTestCase {
    /// Die Paare (deutsch, englisch) aus den Quellen, so wie sie dort stehen.
    private func used() throws -> [(de: String, en: String)] {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources").standardized
        let string = #""((?:[^"\\]|\\.)*)""#
        let patterns = [
            // t("de", "en"), toggle("de", "en", …) und die anderen Bausteine.
            #"(?<![\w.$])(?:t|toggle|picker|numbers|words|text|note|Words|add)\(\s*"# + string + #",\s*"# + string,
            #"model\.t\(\s*"# + string + #",\s*"# + string,
            #"L10n\.text\(lang,\s*"# + string + #",\s*"# + string,
            // (Kennung, deutsch, englisch) in Auswahllisten.
            #"[\[,]\s*\("# + #""(?:[^"\\]|\\.)*",\s*"# + string + #",\s*"# + string + #"\)"#,
            // Die Namen der Seiten.
            #""\w+": \("# + string + #",\s*"# + string + #"\)"#,
        ]
        var found: [(String, String)] = [], seen: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path).sorted()
        where file.hasSuffix(".swift") && !file.hasPrefix("Shots") && !file.hasPrefix("Selftest") && !file.hasPrefix("L10n") {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            XCTAssertNil(text.range(of: #"(german(\(\))?|\bde) \? ""#, options: .regularExpression), "\(file): Text an L10n vorbei")
            // Nur wo die Oberfläche beschriftet wird.
            guard file.hasPrefix("Settings") || text.contains("L10n.text") else { continue }
            for pattern in patterns {
                let regex = try NSRegularExpression(pattern: pattern)
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let part = { (i: Int) in
                        String(text[Range(match.range(at: i), in: text)!]).replacingOccurrences(of: "\\\"", with: "\"")
                    }
                    let pair = (part(1), part(2))
                    if seen.insert(pair.0 + "|" + pair.1).inserted { found.append(pair) }
                }
            }
        }
        return found
    }

    /// Wörter, die in einer der Sprachen wirklich so heißen wie auf Englisch.
    private let same: [String: Set<String>] = [
        "Es": ["Tokens", "h", "General", "Color", "Notch"],
        "Nl": ["Test", "Context", "Tokens", "Water", "Focus", "Volume", "Caps Lock", "Shift", "Control", "Option", "Agents",
               "Pinchy", "Notch", "Snooze", "Camera"],
        "Fr": ["Licences", "Pages", "h", "Volume", "Actions", "Style", "Option", "Agents", "Tokens", "Notifications"],
        "Zh": ["Caps Lock", "Shift", "Option", "Boo"],
    ]

    /// Eigennamen und Zeichen, die in jeder Sprache so stehen.
    private let names: Set<String> = [
        "Brimsy for Mac", "Brimsy for Mac  (Brimsy )", "Brimsy", "GitHub", "Pomodoro", "⌘F", "Claude Code",
        // Zeitangaben.
        "4 s", "7 s", "12 s",
        // Klänge und die Sprachen in ihrem eigenen Namen.
        "Notchi", "Marimba", "Liquid Glass", "Deutsch", "English", "Español", "Nederlands", "Français", "简体中文",
    ]

    /// Beschriftungen, die ohne `t()` fest im Quelltext stehen.
    func testNoLabelIsWrittenPastTheTable() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources").standardized
        let string = #""((?:[^"\\]|\\.)*)""#
        let patterns = [
            #"(?:Card\(title:|(?<![\w.])Row\(|Button\(|Text\(|Label\(|Link\(|Section\(|(?<![\w])title:)\s*"# + string,
            // (Kennung, Beschriftung) in Auswahllisten.
            #"(?<![\w.])(?<!": )\("[A-Za-z0-9_]+",\s*"# + string + #"\)"#,
        ]
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path).sorted()
        where file.hasPrefix("Settings") && file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for pattern in patterns {
                let regex = try NSRegularExpression(pattern: pattern)
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    var label = String(text[Range(match.range(at: 1), in: text)!])
                    // Eingesetzte Werte zählen nicht.
                    label = label.replacingOccurrences(of: #"\\\((?:[^()]|\([^()]*\))*\)"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                    // Eine Einsetzung mit Text darin zerschneidet das Muster.
                    if !label.contains("\\(") && label.contains(where: \.isLetter) && !names.contains(label) { XCTFail("\(file): fest beschriftet: \(label)") }
                }
            }
        }
    }

    private func holes(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\{\d\}"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range, in: text)!]) }.sorted()
    }

    func testEveryTextHasAllSixLanguages() throws {
        let pairs = try used()
        XCTAssertGreaterThan(pairs.count, 320)
        var keys: Set<String> = []
        for (de, en) in pairs {
            XCTAssertFalse(de.isEmpty, en)
            XCTAssertFalse(en.isEmpty, de)
            XCTAssertEqual(holes(de), holes(en), en)
            guard let row = L10n.row(de: de, en: en) else {
                XCTFail("ohne Übersetzung: \(en) (\(de))")
                continue
            }
            keys.insert(L10n.table[en + "|" + de] == nil ? en : en + "|" + de)
            XCTAssertEqual(row.count, L10n.others.count, en)
            for (lang, word) in zip(L10n.others, row) {
                XCTAssertFalse(word.trimmingCharacters(in: .whitespaces).isEmpty, "\(lang): \(en)")
                XCTAssertEqual(holes(word), holes(en), "\(lang): \(en)")
                // Heißt es schon auf Deutsch wie auf Englisch, darf es überall so heißen.
                if word == en && de != en && same[lang]?.contains(en) != true { XCTFail("\(lang): englisch geblieben: \(en)") }
            }
        }
        XCTAssertEqual(Set(L10n.table.keys).subtracting(keys), [], "Einträge, die niemand benutzt")
    }

    /// Alle Seiten in allen Sprachen: nichts verlangt, was fehlt, und keine
    /// zwei Zeilen einer Karte mit demselben Titel.
    func testTheSettingsSpeakTheChosenLanguage() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-l10n-\(getpid())")
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        defer { try? FileManager.default.removeItem(at: home) }
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "en-US", twelveHours: false, now: 1000)
        let model = SettingsModel(bar: BarController(engine: engine))
        for lang in ["De", "En", "Es", "Nl", "Fr", "Zh"] {
            model.send(["cmd": "set", "settings": ["language_chosen": true, "language": lang]])
            XCTAssertEqual(model.lang, lang)
            model.showsAntics = true
            model.advanced = true
            var view = SettingsView(model: model, selected: "general")
            view.mascotFor = nil
            // Offen ist höchstens eine Gruppe der Animationen: jede einmal.
            for group in ["celebrates", "worries", "notices", "lingers", "petted", "music", "keys", "calls", "helpers"] {
                model.openDoes = group
                for part in view.parts {
                    for card in part.cards() {
                        XCTAssertEqual(Set(card.rows.map(\.id)).count, card.rows.count, "\(lang) \(part.id) \(card.title)")
                    }
                }
            }
            for target in News.targets where target.row != nil {
                let title = model.t(target.row!.de, target.row!.en)
                let rows = view.parts.first { $0.id == target.part }?.cards().flatMap(\.rows) ?? []
                XCTAssertTrue(rows.contains { $0.id == title }, "\(lang) \(target.part)/\(title)")
            }
        }
        XCTAssertEqual(L10n.missing, [])
    }
}
