import EventKit

/// Termine aus EventKit, erst wenn der Schalter an ist.
final class CalendarService {
    var onEvents: ([[String: Any]]) -> Void = { _ in }
    var onChange: () -> Void = {}
    var enabled = false
    private var store: EKEventStore?
    private var observer: NSObjectProtocol?

    static var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Fragt nur auf den Schalter hin.
    func requestAccess(_ done: @escaping (Bool) -> Void) {
        let s = EKEventStore()
        s.requestFullAccessToEvents { granted, _ in DispatchQueue.main.async { done(granted) } }
        store = s
    }

    func events(from: Any?, to: Any?) {
        onEvents(occurrences(from: from, to: to, cancelled: true))
    }

    /// Für die Meldung vor dem Termin: ohne abgesagte, wie bei den Adressen.
    func upcoming(from: Any?, to: Any?) -> [[String: Any]] {
        occurrences(from: from, to: to, cancelled: false)
    }

    private func occurrences(from: Any?, to: Any?, cancelled: Bool) -> [[String: Any]] {
        let cal = Calendar.current
        guard enabled, Self.authorized, let a = Agenda.date(from, cal), let b = Agenda.date(to, cal),
              let end = cal.date(byAdding: .day, value: 1, to: b) else { return [] }
        let store = self.store ?? EKEventStore()
        self.store = store
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                self?.onChange()
            }
        }
        let found = store.events(matching: store.predicateForEvents(withStart: a, end: end, calendars: nil))
            .filter { cancelled || $0.status != .canceled }
        let items = found.map {
            Agenda.Item(title: $0.title ?? "", place: $0.location ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay)
        }
        return Agenda.occurrences(items, from: a, to: b, calendar: cal)
    }
}
