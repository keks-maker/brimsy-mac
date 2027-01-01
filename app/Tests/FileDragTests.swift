import XCTest

final class FileDragTests: XCTestCase {
    func testOnlyAFileThatWentIntoTheAirCounts() {
        var sense = DragSense(seen: 5)
        var asked = 0
        let file = { asked += 1; return true }
        // Fenster ziehen: die Zwischenablage bleibt, wie sie war.
        XCTAssertFalse(sense.moved(5, hasFile: file))
        XCTAssertEqual(asked, 0)
        // Text ziehen: neu, aber ohne Datei; danach wird nicht mehr gefragt.
        XCTAssertFalse(sense.moved(6, hasFile: { asked += 1; return false }))
        XCTAssertFalse(sense.moved(6, hasFile: file))
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(sense.moved(7, hasFile: file))
        XCTAssertFalse(sense.moved(7, hasFile: file))
        sense.settle(8)
        XCTAssertFalse(sense.moved(8, hasFile: file), "was beim Drücken schon darin lag, ist alt")
    }
}
