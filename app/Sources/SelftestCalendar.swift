import AppKit

extension Selftest {
    /// Eine iCal-Adresse vom Eintragen bis zum Klick auf die Meldung, mit
    /// nachgestelltem Server und Schlüssel: kein Netz, kein Schlüsselbund.
    static func calendar() {
        let s = Stage()
        let start = s.noon.addingTimeInterval(20 * 60)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        CalendarStub.reply = .body("BEGIN:VCALENDAR\nX-WR-CALNAME:Family\nBEGIN:VEVENT\nSUMMARY:Dentist\nLOCATION:Room 4\n"
            + "DTSTART:\(f.string(from: start))\nEND:VEVENT\nEND:VCALENDAR")
        CalendarFeed.protocols = [CalendarStub.self]
        let first = WaitingKeyStore(MemoryKeyStore())
        CalendarHooks.register(keys: first)
        s.engine.startCalendars()
        let locked = { (s.engine.state()["calendars_locked"] as? [String: Any])?["why"] as? String ?? "-" }
        // Der Schlüssel kommt auf einem eigenen Thread.
        let unlock = { for _ in 0..<200 where locked() == "waiting" { usleep(10_000); s.run(0.05) } }
        usleep(200_000)
        check("Start ohne Liste", "Schlüsselbund 0 mal gefragt", "\(first.calls) mal", first.calls == 0)
        s.engine.command(["cmd": "set", "settings": ["appointment_notice": 10]])
        s.settle()
        let secret = "https://calendar.example.com/made-up-secret/basic.ics"
        let wrong = s.engine.addCalendar("http://example.com/x.ics")
        let entered = Date()
        let added = s.engine.addCalendar(secret)
        check("eintragen", "http abgelehnt (2), https angenommen (0)", "\(wrong), \(added)", wrong == 2 && added == 0)
        usleep(100_000)
        let open = locked()
        check("Dialog beim ersten Eintragen", "wartet, Leiste nicht", "\(open), \(String(format: "%.1f s", -entered.timeIntervalSinceNow))",
              open == "waiting" && -entered.timeIntervalSinceNow < 4)
        first.answer.signal()
        unlock()
        let rows = { s.engine.state()["calendars"] as? [[String: Any]] ?? [] }
        let read = { rows().first?["state"] as? String == "fine" }
        for _ in 0..<200 where !read() { usleep(10_000) }
        check("gelesen", "Family, fine", "\(rows().first?["name"] ?? "-"), \(rows().first?["state"] ?? "-")",
              read() && rows().first?["name"] as? String == "Family")
        // Der Thread schickt die Termine nach der Liste.
        usleep(200_000)
        s.run(2)
        let hidden = (try? FileManager.default.contentsOfDirectory(at: s.home.appendingPathComponent("calendars"),
                                                                   includingPropertiesForKeys: nil)) ?? []
        let readable = hidden.compactMap { try? Data(contentsOf: $0) }.contains {
            $0.range(of: Data("example.com".utf8)) != nil || $0.range(of: Data("Dentist".utf8)) != nil
        }
        check("auf der Platte", "Liste und Kopie verschlüsselt", "\(hidden.count) Dateien, lesbar \(readable)",
              hidden.count == 2 && !readable)
        check("20 Minuten vorher", "noch keine Meldung", s.now("peek"), s.now("peek").isEmpty)
        s.skip(10 * 60)
        check("10 Minuten vorher", "Meldung zum Termin", s.now("peek"), s.now("peek").hasPrefix("Appointment"))
        s.run(1)
        s.snap("Meldung")
        // Der Schlüsselbund fragt nach: der Kalender öffnet sich trotzdem.
        let dialog = WaitingKeyStore()
        CalendarHooks.register(keys: dialog)
        s.engine.startCalendars()
        usleep(200_000)
        let asked = Date()
        s.click(CGFloat(s.frame.w) / 2, 30)
        s.run(1)
        let took = -asked.timeIntervalSinceNow
        check("Schlüsselbund fragt", "Leiste wartet nicht", String(format: "%.1f s", took), took < 4 && locked() == "waiting")
        dialog.answer.signal()
        unlock()
        s.run(1)
        check("Klick", "Kalender offen", s.now("panel"), s.now("panel") == "Calendar")
        s.snap("Kalender")
        let model = SettingsModel(bar: s.bar)
        let (window, view) = host(SettingsView(model: model, selected: "calendar", flat: true), .darkAqua)
        picture("Einstellungen", render(view))
        window.close()
        s.engine.command(["cmd": "calendar_remove", "id": rows().first?["id"] as? String ?? ""])
        let empty = { (try? FileManager.default.contentsOfDirectory(atPath: s.home.appendingPathComponent("calendars").path))?.isEmpty ?? true }
        for _ in 0..<200 where !empty() { usleep(10_000) }
        check("entfernen", "keine Zeile, keine Datei", "\(rows().count), leer \(empty())", rows().isEmpty && empty())
        _ = s.engine.addCalendar(secret)
        for _ in 0..<200 where !read() { usleep(10_000); s.run(0.05) }
        let folder = s.home.appendingPathComponent("calendars")
        let files = {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
                .map { "\($0) \((try? Data(contentsOf: folder.appendingPathComponent($0)))?.base64EncodedString() ?? "")" }
        }
        let before = files()
        CalendarHooks.register(keys: MemoryKeyStore(nil))
        s.engine.startCalendars()
        usleep(200_000)
        s.run(1)
        let refused = s.engine.addCalendar("https://calendar.example.com/another/basic.ics")
        usleep(300_000)
        check("Schlüsselbund verweigert", "abgelehnt, Antwort 5, beide Dateien unverändert",
              "\(locked()), \(refused), \(before.count) Dateien, gleich \(files() == before)",
              locked() == "refused" && refused == 5 && before.count == 2 && files() == before)
        CalendarFeed.protocols = []
    }
}

/// Ein Schlüsselbund, dessen Dialog offen steht, bis `answer` kommt.
private final class WaitingKeyStore: CalendarKeyStore {
    let answer = DispatchSemaphore(value: 0)
    private let store: CalendarKeyStore
    private(set) var calls = 0

    init(_ store: CalendarKeyStore = CalendarSeal.keys) { self.store = store }

    func key() -> Data? {
        calls += 1
        _ = answer.wait(timeout: .now() + 8)
        answer.signal()
        return store.key()
    }
}

/// Ein Server, der antwortet, ohne dass etwas das Gerät verlässt.
final class CalendarStub: URLProtocol {
    enum Reply {
        case body(String)
        case status(Int)
        case moved(String)
    }
    static var reply = Reply.status(404)
    static var asked: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.asked = request
        let url = request.url!
        let response = { (code: Int, headers: [String: String]) in
            HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        switch Self.reply {
        case .body(let text):
            client?.urlProtocol(self, didReceive: response(200, [:]), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
        case .status(let code):
            client?.urlProtocol(self, didReceive: response(code, [:]), cacheStoragePolicy: .notAllowed)
        case .moved(let to):
            var next = URLRequest(url: URL(string: to, relativeTo: url)!.absoluteURL)
            next.httpMethod = "GET"
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response(302, ["Location": to]))
            client?.urlProtocol(self, didReceive: response(302, ["Location": to]), cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}
