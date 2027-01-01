import Foundation

/// Die Texte der Mac-App in den sechs Sprachen des Originals. Deutsch und
/// Englisch stehen, wo der Text benutzt wird; die übrigen vier in `table`.
/// Eingesetzte Werte heißen `{0}`, `{1}`, in jeder Sprache gleich.
enum L10n {
    /// Die Sprachen der Brücke ("De", "En", …) in der Reihenfolge der Spalten.
    static let others = ["Es", "Nl", "Fr", "Zh"]

    /// Texte, die verlangt wurden, aber nicht in der Tabelle stehen (für Tests).
    private(set) static var missing: Set<String> = []

    static func row(de: String, en: String) -> [String]? { table[en + "|" + de] ?? table[en] }

    static func text(_ lang: String, _ de: String, _ en: String, _ values: [String] = []) -> String {
        var out = lang == "De" ? de : en
        if let column = others.firstIndex(of: lang) {
            if let row = row(de: de, en: en) { out = row[column] } else { missing.insert(en) }
        }
        for (i, value) in values.enumerated() { out = out.replacingOccurrences(of: "{\(i)}", with: value) }
        return out
    }
}
