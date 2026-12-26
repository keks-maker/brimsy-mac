import Foundation

/// Termine im Format der Brücke (`notchi_core::ical::Occurrence`), ein Eintrag
/// je Tag, an dem sie liegen. Reine Rechnung.
enum Agenda {
    struct Item {
        var title: String
        var place: String
        var start: Date
        var end: Date
        var allDay: Bool
    }

    /// Wie `Date` der Brücke: "2026-11-03".
    static func day(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func date(_ value: Any?, _ calendar: Calendar) -> Date? {
        let parts = (value as? String)?.split(separator: "-").compactMap { Int($0) } ?? []
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `items` zwischen `from` und `to` (beide ganze Tage), sortiert.
    static func occurrences(_ items: [Item], from: Date, to: Date, calendar: Calendar) -> [[String: Any]] {
        let first = calendar.startOfDay(for: from)
        let last = calendar.startOfDay(for: to)
        var out: [(Date, Int, [String: Any])] = []
        for item in items {
            var day = max(calendar.startOfDay(for: item.start), first)
            // Ein Ende um Mitternacht gehört nicht mehr zum nächsten Tag.
            let endDay = calendar.startOfDay(for: max(item.start, item.end.addingTimeInterval(-1)))
            while day <= min(endDay, last) {
                var e: [String: Any] = ["day": Agenda.day(day, calendar), "title": item.title, "place": item.place]
                var order = -1
                if !item.allDay, calendar.isDate(item.start, inSameDayAs: day) {
                    let c = calendar.dateComponents([.hour, .minute], from: item.start)
                    order = c.hour! * 60 + c.minute!
                    e["time"] = order
                }
                out.append((day, order, e))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return out.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}
