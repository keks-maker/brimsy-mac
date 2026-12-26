import Carbon.HIToolbox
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
        service.settle = 0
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

    func testAMarkThatComesAfterTheTextStillKeepsItOut() {
        let pb = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.tests-late-\(getpid())"))
        defer { pb.releaseGlobally() }
        let service = ClipboardService(pasteboard: pb) { FileManager.default.temporaryDirectory }
        service.settle = 0.2
        var read: [String] = []
        service.onText = { read.append($0) }
        let wait = { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
        service.start()
        pb.declareTypes([.string], owner: nil)
        pb.setString("passwort", forType: .string)
        service.check()
        pb.addTypes([NSPasteboard.PasteboardType(ClipboardReader.secretTypes[0])], owner: nil)
        wait()
        XCTAssertEqual(read, [])
        pb.declareTypes([.string], owner: nil)
        pb.setString("harmlos", forType: .string)
        service.check()
        wait()
        service.stop()
        XCTAssertEqual(read, ["harmlos"])
    }

    func testDraggingOutNeverMoves() {
        XCTAssertFalse(DragRule.out.contains(.move))
        XCTAssertFalse(DragRule.out.contains(.generic))
        XCTAssertTrue(DragRule.out.contains(.copy))
    }

    func testADamagedPreferenceFileIsSetAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-prefs-\(getpid())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mac.json")
        try Data("{kaputt".utf8).write(to: url)
        XCTAssertEqual(MacPrefs.load(from: url), MacPrefs())
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(kept.count, 1)
        XCTAssertTrue(kept[0].hasPrefix("mac.json.defekt-"))
    }

    func testRustyFilesIsReadWithItsDefaultsAndFollowedLive() throws {
        let domain = "de.keks.brimsy.tests-rusty-\(getpid())"
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        let rusty = RustyFiles(domain: domain)
        XCTAssertEqual(rusty.look(systemDark: true),
                       .init(dark: true, black: false, material: "glass", surface: 50, accent: "", font: "", textScale: 1))
        XCTAssertFalse(rusty.look(systemDark: false).dark)
        var changes = 0
        rusty.onChange = { changes += 1 }
        rusty.start()
        // Ein anderes Programm schreibt: so meldet sich auch Rusty Files.
        for args in [["theme", "-string", "black"], ["material", "-string", "solid"], ["surfaceWash", "-int", "70"],
                     ["accent", "-string", "#FF8800"], ["textPercent", "-int", "112"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            p.arguments = ["write", domain] + args
            try p.run()
            p.waitUntilExit()
        }
        let until = Date().addingTimeInterval(5)
        while rusty.look(systemDark: false).textScale == 1, Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        rusty.stop()
        XCTAssertGreaterThan(changes, 0, "Änderungen kommen ohne Nachfragen an")
        XCTAssertEqual(rusty.look(systemDark: false),
                       .init(dark: true, black: true, material: "solid", surface: 70, accent: "#FF8800", font: "", textScale: 1.12))
    }

    func testShortcutsAreTheKeysOfTheMac() {
        let chord = KeyChord("Ctrl+Alt+N")
        XCTAssertEqual(chord?.code, UInt32(kVK_ANSI_N))
        XCTAssertEqual(chord?.mods, UInt32(controlKey | optionKey))
        XCTAssertEqual(KeyChord("Win+Shift+F3")?.mods, UInt32(cmdKey | shiftKey))
        XCTAssertNil(KeyChord("Hyper+N"))
        XCTAssertEqual(KeyChord.text(code: kVK_ANSI_N, flags: [.control, .option]), "Ctrl+Alt+N")
        XCTAssertEqual(KeyChord.symbols("Ctrl+Alt+N"), "⌃⌥N")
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

final class HotkeyTests: XCTestCase {
    /// Registriert wirklich, aber eine Kombination, die niemand drückt.
    func testAShortcutRegistersWithoutAccessibility() {
        let keys = Hotkeys()
        keys.set(["open": "Ctrl+Alt+Shift+Win+F19"])
        XCTAssertEqual(keys.taken, [])
        keys.set([:])
    }
}
