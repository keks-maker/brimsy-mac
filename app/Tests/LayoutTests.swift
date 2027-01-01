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
    func testTheHiddenNotchIsFeltAtTheTopEdgeOnly() {
        let screen = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let zone = NotchLayout.edgeZone(screen: screen, center: 960, width: 150, cutout: 0, scale: 1)
        XCTAssertEqual(zone, CGRect(x: -1035, y: 1277, width: 150, height: 3))
        XCTAssertTrue(NotchLayout.inEdge(CGPoint(x: -960, y: 1280), zone), "ganz oben")
        XCTAssertFalse(NotchLayout.inEdge(CGPoint(x: -960, y: 1270), zone))
        XCTAssertFalse(NotchLayout.inEdge(CGPoint(x: -700, y: 1280), zone))
        // Neben einer echten Notch zählt diese selbst.
        let real = NotchLayout.edgeZone(screen: screen, center: 960, width: 185, cutout: 32, scale: 1)
        XCTAssertEqual(real.height, 32)
        XCTAssertTrue(NotchLayout.inEdge(CGPoint(x: -960, y: 1260), real))
    }

    /// Nachgestellt: zwei Bildschirme, der zweite links und höher.
    func testTheUsersScreenIsFoundByPointerAndFrontWindow() {
        let frames = [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -2560, y: 0, width: 2560, height: 1440)]
        XCTAssertEqual(FollowWatch.index(of: CGPoint(x: 100, y: 1080), in: frames), 0, "Oberkante zählt mit")
        XCTAssertEqual(FollowWatch.index(of: CGPoint(x: -1, y: 1440), in: frames), 1)
        XCTAssertNil(FollowWatch.index(of: CGPoint(x: 100, y: 1300), in: frames))
        func window(_ pid: pid_t, _ layer: Int, _ r: CGRect) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: r.dictionaryRepresentation as NSDictionary]
        }
        // Die Fensterliste zählt von oben links des ersten Bildschirms.
        let list = [window(7, 25, CGRect(x: 10, y: 10, width: 400, height: 400)),
                    window(8, 0, CGRect(x: 10, y: 10, width: 400, height: 400)),
                    window(7, 0, CGRect(x: -2000, y: -300, width: 800, height: 600)),
                    window(7, 0, CGRect(x: 10, y: 10, width: 400, height: 400))]
        XCTAssertEqual(FollowWatch.index(ofFront: list, pid: 7, frames: frames), 1, "das vorderste Fenster zählt")
        XCTAssertNil(FollowWatch.index(ofFront: list, pid: 9, frames: frames))
        // Mitte außerhalb aller Bildschirme: wo am meisten liegt, sonst der nächste.
        let over = [window(9, 0, CGRect(x: -100, y: -400, width: 800, height: 700))]
        XCTAssertEqual(FollowWatch.index(ofFront: over, pid: 9, frames: frames), 0)
        let beyond = [window(9, 0, CGRect(x: -3600, y: 100, width: 300, height: 300))]
        XCTAssertEqual(FollowWatch.index(ofFront: beyond, pid: 9, frames: frames), 1)
    }

    func testTheCoreDecidesWhereTheNotchStays() {
        let screens: [[String: Any]] = [["id": "a", "rect": [0, 0, 1920, 1080], "main": true],
                                        ["id": "b", "rect": [-2560, 0, 0, 1440], "main": false]]
        XCTAssertEqual(Engine.followStay(["here": "b", "wanted": [0, 0, 1920, 1080], "screens": screens]), 1)
        XCTAssertEqual(Engine.followStay(["here": "weg", "wanted": [-2560, 0, 0, 1440], "screens": screens]), 1)
        XCTAssertEqual(Engine.followStay(["here": "", "screens": screens]), 0)
        XCTAssertEqual(Engine.followStay(["here": "", "screens": [[String: Any]]()]), -1)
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
