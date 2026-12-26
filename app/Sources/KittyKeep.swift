import AppKit
import SwiftTerm

/// Kitty-Bilder stehen nur im Datenstrom, nicht in Rex' Schnappschuss. Was
/// davon ankam, wird hier behalten (nur im Speicher, höchstens `limit`) und
/// nach jedem Neuladen wieder eingespielt: Übertragungen und Platzhalter
/// (`U=1`) immer, an den Cursor gesetzte Bilder nur, wenn die Zeile darüber
/// noch dieselbe ist.
struct KittyKeep {
    static let limit = 8 << 20
    private static let open = Data("\u{1b}_G".utf8), close = Data("\u{1b}\\".utf8)

    private struct Entry {
        var bytes: Data
        var id: String?
        /// Ort eines an den Cursor gesetzten Bildes.
        var at: (row: Int, col: Int, above: Int, text: String)?
    }

    private var entries: [Entry] = []
    private var size = 0
    /// Ein angefangenes Kommando über mehrere Stücke.
    private var partial = Data()
    /// Die Teile einer Übertragung mit `m=1`.
    private var chunks: Entry?

    var count: Int { entries.count }

    /// Gibt `bytes` an das Terminal und merkt sich die Bildkommandos darin.
    mutating func feed(_ bytes: Data, into term: TerminalView) {
        var rest = bytes
        let give = { (d: Data) in if !d.isEmpty { term.feed(byteArray: [UInt8](d)[...]) } }
        while !rest.isEmpty {
            if partial.isEmpty {
                guard let start = rest.range(of: Self.open) else { return give(rest) }
                give(Data(rest[rest.startIndex..<start.lowerBound]))
                partial = Self.open
                rest = Data(rest[start.upperBound...])
                continue
            }
            // Das Ende kann über die Grenze zweier Stücke gehen.
            let before = partial.count
            partial.append(rest)
            let from = partial.startIndex + max(before - 1, Self.open.count)
            guard from < partial.endIndex, let end = partial.range(of: Self.close, in: from..<partial.endIndex) else {
                if partial.count > Self.limit {
                    give(partial)
                    partial = Data()
                }
                return
            }
            let command = Data(partial[partial.startIndex..<end.upperBound])
            rest = Data(partial[end.upperBound...])
            partial = Data()
            note(command, term)
            give(command)
        }
    }

    private static func keys(_ command: Data) -> [String: String] {
        let body = command.dropFirst(open.count)
        let control = body.prefix { $0 != UInt8(ascii: ";") && $0 != 0x1b }
        var out: [String: String] = [:]
        for pair in String(decoding: control, as: UTF8.self).split(separator: ",") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    private static func line(_ term: TerminalView, _ row: Int) -> String {
        let t = term.terminal!
        return String((0..<t.cols).compactMap { t.getCharacter(col: $0, row: row) })
            .replacingOccurrences(of: "\0", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private mutating func note(_ command: Data, _ term: TerminalView) {
        let k = Self.keys(command)
        let id = k["i"] ?? k["I"]
        if var open = chunks {
            open.bytes.append(command)
            chunks = open.bytes.count > Self.limit ? nil : open
            if k["m"] != "1", let done = chunks {
                chunks = nil
                add(done)
            }
            return
        }
        let action = k["a"] ?? "t"
        if action == "d" {
            entries.removeAll { id == nil || $0.id == id }
            size = entries.reduce(0) { $0 + $1.bytes.count }
            return
        }
        guard ["t", "T", "p"].contains(action) else { return }
        var entry = Entry(bytes: command, id: id)
        // Nur ohne Platzhalter hängt das Bild an der Cursorstelle.
        if action != "t", k["U"] != "1" {
            let c = term.terminal.getCursorLocation()
            var above = 1
            while above <= c.y, Self.line(term, c.y - above).isEmpty { above += 1 }
            entry.at = above <= c.y ? (c.y, c.x, above, Self.line(term, c.y - above)) : (c.y, c.x, 0, "")
        }
        if k["m"] == "1" {
            chunks = entry
        } else {
            add(entry)
        }
    }

    private mutating func add(_ entry: Entry) {
        entries.append(entry)
        size += entry.bytes.count
        while size > Self.limit, !entries.isEmpty { size -= entries.removeFirst().bytes.count }
    }

    /// Nach dem Neuladen: alles Behaltene wieder einspielen.
    func restore(into term: TerminalView) {
        guard !entries.isEmpty else { return }
        let cursor = term.terminal.getCursorLocation()
        let give = { (s: String) in term.feed(text: s) }
        for e in entries {
            if let at = e.at {
                var row = at.row
                if at.above > 0 {
                    guard let found = (0..<term.terminal.rows).first(where: { Self.line(term, $0) == at.text }),
                          found + at.above < term.terminal.rows else { continue }
                    row = found + at.above
                } else if row >= term.terminal.rows {
                    continue
                }
                give("\u{1b}[\(row + 1);\(at.col + 1)H")
            }
            term.feed(byteArray: [UInt8](e.bytes)[...])
        }
        give("\u{1b}[\(cursor.y + 1);\(cursor.x + 1)H")
    }
}
