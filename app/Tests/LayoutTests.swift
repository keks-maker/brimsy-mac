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
