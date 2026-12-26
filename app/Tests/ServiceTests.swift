import AppKit
import XCTest

final class ServiceTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    private func date(_ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
    }

    func testAgendaUsesTheDaysOfTheBridge() {
        XCTAssertEqual(Agenda.day(date(3), calendar), "2026-11-03")
        XCTAssertEqual(Agenda.date("2026-11-03", calendar), date(3))
        XCTAssertNil(Agenda.date("morgen", calendar))
    }

    func testAnEventOverSeveralDaysStandsOnEachAndEndsBeforeMidnight() {
        let trip = Agenda.Item(title: "Reise", place: "", start: date(2, 18), end: date(4), allDay: false)
        let out = Agenda.occurrences([trip], from: date(1), to: date(30), calendar: calendar)
        XCTAssertEqual(out.map { $0["day"] as? String }, ["2026-11-02", "2026-11-03"])
        XCTAssertEqual(out[0]["time"] as? Int, 18 * 60)
        XCTAssertNil(out[1]["time"])
    }

    func testMediaDiffsAreMerged() {
        var state = MediaState()
        XCTAssertTrue(state.apply(line: Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"a.b","title":"Lied","artist":"Band","durationMicros":2000000,"playing":true}}"#.utf8)))
        XCTAssertTrue(state.apply(line: Data(#"{"type":"data","diff":true,"payload":{"playing":false,"artist":null}}"#.utf8)))
        let s = state.session(appName: "App")!
        XCTAssertEqual(s["title"] as? String, "Lied")
        XCTAssertEqual(s["artist"] as? String, "")
        XCTAssertEqual(s["playing"] as? Bool, false)
        XCTAssertEqual(s["duration"] as? Double, 2)
        XCTAssertFalse(state.apply(line: Data("kaputt".utf8)))
    }

    func testConfidentialCopiesAreNeverRead() {
        let pb = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.tests-\(getpid())"))
        defer { pb.releaseGlobally() }
        for secret in ClipboardReader.secretTypes + [ClipboardReader.ownType.rawValue] {
            let type = NSPasteboard.PasteboardType(secret)
            pb.declareTypes([.string, type], owner: nil)
            pb.setString("geheim", forType: .string)
            pb.setData(Data(), forType: type)
            XCTAssertEqual(ClipboardReader.read(pb), .skipped, secret)
        }
        pb.declareTypes([.string], owner: nil)
        pb.setString("Hallo", forType: .string)
        XCTAssertEqual(ClipboardReader.read(pb), .text("Hallo"))
    }

    func testCopiedImagesAreReadableOnlyByTheUser() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-clips-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(ClipboardService.write(Data([1]), to: dir, name: "a.png"))
        let mode = { (p: String) in (try FileManager.default.attributesOfItem(atPath: p))[.posixPermissions] as? Int }
        XCTAssertEqual(try mode(dir.path), 0o700)
        XCTAssertEqual(try mode(dir.appendingPathComponent("a.png").path), 0o600)
    }

    func testNothingIsReadBeforeTheClipboardIsOn() {
        let pb = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.tests-off-\(getpid())"))
        defer { pb.releaseGlobally() }
        let service = ClipboardService(pasteboard: pb) { FileManager.default.temporaryDirectory }
        var read: [String] = []
        service.onText = { read.append($0) }
        pb.declareTypes([.string], owner: nil)
        pb.setString("vorher", forType: .string)
        service.check()
        XCTAssertFalse(service.polling)
        service.start()
        service.check()
        XCTAssertEqual(read, [], "was vor dem Einschalten kopiert wurde, bleibt draußen")
        pb.declareTypes([.string], owner: nil)
        pb.setString("danach", forType: .string)
        service.check()
        service.stop()
        XCTAssertEqual(read, ["danach"])
    }

    func testBluetoothBatteriesTakeTheWeakerBud() {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Buds":{"device_address":"AA","device_minorType":"Headphones","device_batteryLevelLeft":"80%","device_batteryLevelRight":"60%"}},{"Ohne":{}}]}]}"#
        let found = DeviceParser.bluetooth(Data(json.utf8))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0]["percent"] as? Int, 60)
        XCTAssertEqual(found[0]["kind"] as? String, "headset")
        XCTAssertEqual(DeviceParser.merge(found, [["name": "Buds"], ["name": "Magic Mouse"]]).count, 2)
    }
}
