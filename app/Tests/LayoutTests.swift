import XCTest

final class LayoutTests: XCTestCase {
    /// Ein breiter Bildschirm: 2752 Punkte, Statussymbole ab 1511.
    func testTheStatusItemsLimitTheWidthAroundTheCentre() {
        XCTAssertEqual(NotchLayout.maxWidth(center: 1376, menuEnd: 495, statusStart: 1511), 266)
    }

    func testTheNearerSideCounts() {
        XCTAssertEqual(NotchLayout.maxWidth(center: 960, menuEnd: 900, statusStart: 1511), 116)
    }

    func testWithoutAccessibilityAFixedLimit() {
        XCTAssertEqual(NotchLayout.maxWidth(center: 1376, menuEnd: nil, statusStart: nil), 250)
        XCTAssertEqual(NotchLayout.maxWidth(center: 1376, menuEnd: nil, statusStart: 1451), 146)
    }

    func testNeverNarrowerThanTheFigure() {
        XCTAssertEqual(NotchLayout.maxWidth(center: 960, menuEnd: 495, statusStart: 700), 80)
    }

    /// Krumme Höhen (Bewegung, 125 %): das Fenster ist ganz, der Körper hängt
    /// an der Oberkante und behält seine Maße.
    func testTheBodyHangsFromTheTopOfAWholeWindow() {
        for (h, k) in [(153.2, 1.0), (34.0, 1.25), (236.7, 1.25), (34.0, 1.0)] as [(CGFloat, CGFloat)] {
            let s = NotchLayout.surface(size: CGSize(width: 244, height: h), body: CGSize(width: 200, height: h), scale: k)
            XCTAssertEqual(s.window.height, (h * k).rounded(.up))
            XCTAssertEqual(s.body.maxY, s.window.height, accuracy: 1e-9)
            XCTAssertEqual(s.body.height, h * k, accuracy: 1e-9)
            XCTAssertEqual(s.body.midX, s.window.width / 2, accuracy: 1e-9)
        }
    }

    func testMenusAreRememberedPerScreen() {
        var m = MenuMemory()
        XCTAssertNil(m.width("a"))
        m.record("a", pid: 1, width: 500)
        m.record("b", pid: 2, width: 300)
        XCTAssertEqual(m.width("a"), 500)
        XCTAssertEqual(m.width("b"), 300)
        XCTAssertEqual(m.width("c"), 500, "unbekannt: der breiteste")
        m.record("b", pid: 3, width: 700)
        XCTAssertEqual(m.width("a"), 500)
        m.forget(1)
        XCTAssertEqual(m.width("a"), 700)
    }
}

final class PointerPlaceTests: XCTestCase {
    /// Auch auf einem zweiten Monitor links unten und bei Skalierung.
    func testScreenPointBecomesSurfacePoint() {
        let window = CGRect(x: -900, y: 800, width: 300, height: 100)
        XCTAssertEqual(NotchLayout.local(CGPoint(x: -750, y: 900), window: window, scale: 1), CGPoint(x: 150, y: 0))
        XCTAssertEqual(NotchLayout.local(CGPoint(x: -750, y: 750), window: window, scale: 1.5), CGPoint(x: 100, y: 100))
    }
}
