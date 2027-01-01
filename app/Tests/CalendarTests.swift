import XCTest

/// Abruf, Schlüssel und Verschlüsselung der iCal-Adressen. Nichts geht ins
/// Netz, und der echte Schlüsselbund bleibt unberührt.
final class CalendarTests: XCTestCase {
    private let url = "https://calendar.example.com/made-up-secret/basic.ics"

    override func setUp() {
        CalendarFeed.protocols = [CalendarStub.self]
    }

    override func tearDown() {
        CalendarFeed.protocols = []
        CalendarSeal.keys = MemoryKeyStore()
    }

    func testWhatIsSealedShowsNothingAndOpensOnlyWithItsKey() {
        let plain = Data(url.utf8)
        CalendarSeal.keys = MemoryKeyStore()
        let shut = CalendarSeal.seal(plain)!
        XCTAssertNil(shut.range(of: Data("example.com".utf8)))
        XCTAssertEqual(CalendarSeal.unseal(shut), plain)
        CalendarSeal.keys = MemoryKeyStore()
        XCTAssertNil(CalendarSeal.unseal(shut), "anderer Schlüssel")
        CalendarSeal.keys = MemoryKeyStore(nil)
        XCTAssertNil(CalendarSeal.seal(plain), "ohne Schlüssel nichts auf die Platte")
    }

    func testAPageComesWithoutCookiesOrAnythingAboutTheUser() {
        CalendarStub.reply = .body("BEGIN:VCALENDAR\nEND:VCALENDAR")
        let (code, body) = CalendarFeed.fetch(url, timeout: 5, max: 1000)
        XCTAssertEqual(code, 200)
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "BEGIN:VCALENDAR\nEND:VCALENDAR")
        XCTAssertEqual(CalendarStub.asked?.value(forHTTPHeaderField: "User-Agent"), "Brimsy")
        XCTAssertNil(CalendarStub.asked?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(CalendarFeed.configuration.httpCookieStorage)
        XCTAssertNil(CalendarFeed.configuration.urlCache)
    }

    func testARedirectIsToldWholeAndNotFollowed() {
        CalendarStub.reply = .moved("http://other.example.com/x.ics")
        let (code, to) = CalendarFeed.fetch(url, timeout: 5, max: 1000)
        XCTAssertEqual(code, 302)
        XCTAssertEqual(String(decoding: to, as: UTF8.self), "http://other.example.com/x.ics")
        XCTAssertEqual(CalendarStub.asked?.url?.absoluteString, url, "nicht befolgt")
    }

    func testTooMuchAnErrorAndAnythingButHttpsBringNothing() {
        CalendarStub.reply = .body(String(repeating: "x", count: 2000))
        XCTAssertEqual(CalendarFeed.fetch(url, timeout: 5, max: 1000).0, CalendarFeed.tooBig)
        CalendarStub.reply = .status(404)
        XCTAssertEqual(CalendarFeed.fetch(url, timeout: 5, max: 1000).0, 404)
        CalendarStub.asked = nil
        XCTAssertEqual(CalendarFeed.fetch("http://example.com/x.ics", timeout: 5, max: 1000).0, CalendarFeed.failed)
        XCTAssertNil(CalendarStub.asked)
    }

    /// Nur die Zeilen der Meldung: was macOS meldet, wird im Selbsttest nie erfragt.
    func testMacEventsAreOnlyReadWhenSwitchedOn() {
        XCTAssertEqual(CalendarService().upcoming(from: "2026-12-01", to: "2026-12-04").count, 0)
    }
}
