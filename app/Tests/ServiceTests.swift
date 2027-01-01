import Carbon.HIToolbox
import AppKit
import XCTest
import notify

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

    private func playersLine(_ entries: [String], elected: Int = 2) -> Data {
        Data(#"{"type":"players","elected":\#(elected),"players":[\#(entries.joined(separator: ","))]}"#.utf8)
    }

    private func player(_ pid: Int, _ title: String, playing: Bool = true, art: String? = nil) -> String {
        let cover = art.map { #","artworkData":"\#($0)""# } ?? ""
        return #"{"processIdentifier":\#(pid),"bundleIdentifier":"a.p\#(pid)","title":"\#(title)","playing":\#(playing)\#(cover)}"#
    }

    func testPlayersAreKeptWithTheirArtwork() {
        var p = PlayerStates()
        XCTAssertFalse(p.apply(line: Data(#"{"type":"data","payload":{}}"#.utf8)))
        XCTAssertTrue(p.apply(line: playersLine([player(1, "Eins", art: "AAAA"), player(2, "Zwei"), player(3, "", playing: false)])))
        XCTAssertEqual(p.pids, [1, 2], "angemeldet ohne Lied und still zählt nicht")
        XCTAssertTrue(p.several)
        XCTAssertTrue(p.players[1]!.newArt)
        // Dasselbe Lied ohne Cover: das alte bleibt. Ein anderes: es geht.
        XCTAssertTrue(p.apply(line: playersLine([player(1, "Eins", playing: false), player(2, "Zwei")])))
        XCTAssertNotNil(p.players[1]!.artwork)
        XCTAssertFalse(p.players[1]!.newArt)
        XCTAssertTrue(p.apply(line: playersLine([player(1, "Neu")])))
        XCTAssertNil(p.players[1]!.artwork)
        XCTAssertFalse(p.several)
    }

    func testWithOnePlayerTheSystemSessionGoesOnAsBefore() {
        let service = MediaService()
        var sessions: [String?] = [], lists: [Int] = []
        service.onSession = { sessions.append($0?["title"] as? String) }
        service.onPlayers = { lists.append(($0["players"] as? [Any])?.count ?? -1) }
        let data = { (t: String) in
            Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"a.b","title":"\#(t)","playing":true}}"#.utf8)
        }
        service.take(line: data("Allein"))
        service.take(line: playersLine([player(1, "Allein")]))
        XCTAssertEqual(sessions, ["Allein"])
        XCTAssertEqual(lists, [], "mit einem erfährt die Brücke nichts")
        service.take(line: playersLine([player(1, "Allein"), player(2, "Zweiter")]))
        service.take(line: data("Zweiter"))
        XCTAssertEqual(sessions, ["Allein"], "bei mehreren wählt die Brücke")
        XCTAssertEqual(lists, [2])
        service.take(line: playersLine([player(2, "Zweiter")]))
        XCTAssertEqual(sessions, ["Allein", "Zweiter"])
        XCTAssertEqual(lists, [2, 0])
    }

    func testWithoutTheAdapterNoListIsLeftBehind() {
        let service = MediaService()
        var lists: [Int] = [], sessions = 0
        service.onSession = { _ in sessions += 1 }
        service.onPlayers = { lists.append(($0["players"] as? [Any])?.count ?? -1) }
        service.take(line: playersLine([player(1, "Eins"), player(2, "Zwei")]))
        service.fallback()
        XCTAssertEqual(lists, [2, 0])
        XCTAssertEqual(sessions, 1, "was gezeigt war, geht mit")
    }

    func testCommandsToAChosenPlayer() {
        XCTAssertEqual(MediaService.targetArguments("playpause", seconds: 0, pid: 7), ["target", "7", "send", "2"])
        XCTAssertEqual(MediaService.targetArguments("seek", seconds: 1.5, pid: 7), ["target", "7", "seek", "1500000"])
        XCTAssertNil(MediaService.targetArguments("volume", seconds: 0, pid: 7))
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
    }
}

/// Erfundene Geräte und Adressen.
final class DeviceTests: XCTestCase {
    private typealias P = DeviceParser

    private let known = [
        P.Known(name: "Maus X", address: "AA:00:00:00:00:01", minor: "Mouse", vendor: 0x1111, product: 1, percent: 90),
        P.Known(name: "Demo Keys", address: "AA:00:00:00:00:02", minor: "Keyboard", vendor: 0x1111, product: 2),
    ]
    private let accessories = [
        P.Accessory(name: "Maus X", identifier: "UID-1", category: "Mouse", percent: 100, vendor: 0x1111, product: 1),
        P.Accessory(name: "Demo Keys", identifier: "UID-2", category: "Mouse", percent: 50, charging: true, vendor: 0x1111, product: 2),
    ]
    private let addresses = ["UID-1": "aa-00-00-00-00-01", "UID-2": "aa-00-00-00-00-02"]

    func testTheAccessoryListAddsTheKeyboardWithoutDoubles() {
        let out = P.readings(known: known, registry: [.init(name: "Maus X", address: "aa-00-00-00-00-01", percent: 80)],
                             accessories: accessories, addresses: addresses)
        XCTAssertEqual(out.map { $0["id"] as? String }, ["aa-00-00-00-00-01", "aa-00-00-00-00-02"])
        XCTAssertEqual(out.map { $0["percent"] as? Int }, [100, 50])
        XCTAssertEqual(out.map { $0["kind"] as? String }, ["mouse", "keyboard"])
        XCTAssertEqual(out[1]["charging"] as? Bool, true)
        // Ohne Zuordnung der Kennung hilft Hersteller, Modell und Name.
        XCTAssertEqual(P.readings(known: known, accessories: accessories).count, 2)
    }

    func testTheLevelComesFromTheAccessoryListThenTheRegistryThenTheProfiler() {
        let registry = [P.Registry(name: "Maus X", address: "aa-00-00-00-00-01", percent: 80)]
        let list = [P.Accessory(name: "Maus X", identifier: "UID-1", category: "Mouse", percent: 70)]
        func level(_ r: [P.Registry], _ a: [P.Accessory]) -> Int? {
            P.readings(known: [known[0]], registry: r, accessories: a, addresses: addresses)[0]["percent"] as? Int
        }
        XCTAssertEqual(level(registry, list), 70)
        XCTAssertEqual(level(registry, []), 80)
        XCTAssertEqual(level([], list), 70)
        XCTAssertEqual(level([], []), 90)
    }

    func testIdsOfTheRegistryStayAsSaved() {
        let trackpad = P.Known(name: "Feld", address: "AA:00:00:00:00:03", minor: "Magic Trackpad")
        let out = P.readings(known: [trackpad], registry: [.init(name: "Feld", address: "aa-00-00-00-00-03", percent: 70)],
                             accessories: [.init(name: "Feld", identifier: "aa-00-00-00-00-03", percent: 75)])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0]["id"] as? String, "aa-00-00-00-00-03")
        XCTAssertEqual(out[0]["percent"] as? Int, 75)
    }

    func testAPercentWithAProtectedSpaceIsRead() {
        let json = "{\"SPBluetoothDataType\":[{\"device_connected\":[{\"M\":{\"device_batteryLevelMain\":\"100\u{a0}%\"}},{\"N\":{\"device_batteryLevel\":\"40\u{202f}%\"}}]}]}"
        XCTAssertEqual(P.connected(Data(json.utf8)).compactMap(\.percent).sorted(), [40, 100])
        XCTAssertNil(P.parse(Data("kaputt".utf8)))
    }

    func testNoMissingSourceRenamesADevice() {
        let pad = P.Known(name: "Feld", address: "AA:00:00:00:00:03", minor: "Magic Trackpad", percent: 100)
        let all = known + [pad]
        let registry = [P.Registry(name: "Feld", address: "aa-00-00-00-00-03", percent: 100)]
        let acc = accessories + [P.Accessory(name: "Feld", identifier: "aa-00-00-00-00-03", category: "Trackpad", percent: 100)]
        let expected = ["aa-00-00-00-00-01 mouse", "aa-00-00-00-00-02 keyboard", "aa-00-00-00-00-03 other"]
        func list(_ r: [[String: Any]]) -> [String] { r.map { "\($0["id"]!) \($0["kind"]!)" }.sorted() }
        var memory = DeviceMemory()
        XCTAssertEqual(list(memory.round(fresh: all, registry: registry, accessories: acc, addresses: addresses).readings), expected)
        for (fresh, reg, a, map) in [(nil, registry, acc, addresses), (all, [], acc, addresses),
                                     (all, registry, [], addresses), (all, registry, acc, [:]), (nil, registry, acc, [:])]
            as [([P.Known]?, [P.Registry], [P.Accessory], [String: String])] {
            var later = memory
            let got = list(later.round(fresh: fresh, registry: reg, accessories: a, addresses: map).readings)
            // Die Tastatur kennt ohne Stromquellen niemand mit Akkustand.
            XCTAssertEqual(got, a.isEmpty ? [expected[0], expected[2]] : expected)
        }
        // Auch ohne eine erste Antwort von system_profiler.
        var cold = DeviceMemory()
        XCTAssertEqual(list(cold.round(fresh: nil, registry: registry, accessories: acc, addresses: addresses).readings), expected)
    }

    func testTheSameNameWithAnotherAddressIsAnotherDevice() {
        let two = [P.Known(name: "Maus X", address: "AA:00:00:00:00:01", percent: 10),
                   P.Known(name: "Maus X", address: "AA:00:00:00:00:04", percent: 20)]
        XCTAssertEqual(P.readings(known: two).count, 2)
        let other = P.readings(known: [two[0]], registry: [.init(name: "Maus X", address: "aa-00-00-00-00-05", percent: 30)])
        XCTAssertEqual(other.map { $0["percent"] as? Int }, [10, 30])
        XCTAssertNil(P.find(two, addresses: ["aa-00-00-00-00-05"], name: "Maus X"))
    }

    /// Wie macOS Ohrhörer liefert: "Combined" mit Teilen, das Case für sich.
    private func source(_ part: String, _ percent: Int, charging: Bool = false, name: String = "Hörer X",
                        more: [String: Any] = [:]) -> [String: Any] {
        ["Type": "Accessory Source", "Name": name, "Part Identifier": part, "Current Capacity": percent,
         "Max Capacity": 100, "Is Charging": charging, "Group Identifier": "G-1", "Accessory Identifier": "UID-\(part)",
         "Accessory Category": part == "Case" ? "Audio Battery Case" : "Headset", "Vendor ID": 0x2222, "Product ID": 7]
            .merging(more) { _, b in b }
    }

    private var buds: P.Known {
        P.connected(Data("{\"SPBluetoothDataType\":[{\"device_connected\":[{\"Hörer X\":{\"device_address\":\"AA:00:00:00:00:07\",\"device_minorType\":\"Headphones\",\"device_vendorID\":\"0x2222\",\"device_productID\":\"0x0007\",\"device_batteryLevelLeft\":\"100\u{a0}%\",\"device_batteryLevelRight\":\"90\u{a0}%\",\"device_batteryLevelCase\":\"1\u{a0}%\"}}]}]}".utf8))[0]
    }

    func testEarbudsAndCaseAreOneDeviceAndTheChargingCaseStaysApart() {
        let combined = source("Combined", 100, more: ["Combined Parts": [source("Left", 100), source("Right", 90)]])
        let box = source("Case", 2, charging: true, name: "Case von Hörer X")
        for list in [[box, combined], [combined, box]] {
            let out = P.readings(known: [buds], accessories: list.compactMap(P.Accessory.init))
            XCTAssertEqual(out.count, 1)
            XCTAssertEqual(out[0]["id"] as? String, "aa-00-00-00-00-07")
            XCTAssertEqual(out[0]["kind"] as? String, "headset")
            XCTAssertEqual(out[0]["percent"] as? Int, 90)
            XCTAssertEqual(out[0]["charging"] as? Bool, false)
            XCTAssertEqual(out[0]["parts"] as? [String: Int], ["left": 100, "right": 90, "case": 2])
        }
    }

    func testMissingPartsAreLeftOutAndACaseAloneIsNoDevice() {
        let one = source("Combined", 70, more: ["Combined Parts": [source("Right", 70)]])
        var cased = buds
        cased.parts = [:]
        cased.percent = nil
        let out = P.readings(known: [cased], accessories: [one].compactMap(P.Accessory.init))
        XCTAssertEqual(out[0]["parts"] as? [String: Int], ["right": 70])
        XCTAssertEqual(out[0]["percent"] as? Int, 70)
        let box = [source("Case", 50, name: "Case von Hörer X")].compactMap(P.Accessory.init)
        XCTAssertTrue(P.readings(known: [], accessories: box).isEmpty)
        // Ohne die Quellen stehen die Teile von system_profiler da.
        XCTAssertEqual(P.readings(known: [buds])[0]["parts"] as? [String: Int], ["left": 100, "right": 90, "case": 1])
        XCTAssertEqual(P.readings(known: [buds])[0]["percent"] as? Int, 90)
    }

    func testTheCaseAloneNeverGivesTheHeadphonesALevel() {
        let json = "{\"SPBluetoothDataType\":[{\"device_connected\":[{\"Hörer X\":{\"device_address\":\"AA:00:00:00:00:07\",\"device_batteryLevelCase\":\"3\u{a0}%\"}}]}]}"
        XCTAssertTrue(P.bluetooth(Data(json.utf8)).isEmpty)
    }

    func testCombinedWithoutPartsStaysWithItsCase() {
        let list = [source("Case", 4, name: "Case von Hörer X"), source("Combined", 80)].compactMap(P.Accessory.init)
        let out = P.readings(known: [], accessories: list)
        XCTAssertEqual(out.map { $0["percent"] as? Int }, [80])
        XCTAssertEqual(out.first?["parts"] as? [String: Int], ["case": 4])
    }

    func testAnEarlierPairOfTheSameNameDoesNotDoubleTheNewOne() {
        let old = P.Known(name: "Hörer X", address: "AA:00:00:00:00:08", minor: "Headphones", percent: 60)
        let new = P.Known(name: "Hörer X", address: "AA:00:00:00:00:09", minor: "Headphones", percent: 70)
        let list = [source("Combined", 70)].compactMap(P.Accessory.init)
        var memory = DeviceMemory()
        _ = memory.round(fresh: [old])
        for fresh in [[new], nil] {
            let out = memory.round(fresh: fresh, accessories: list).readings
            XCTAssertEqual(out.map { $0["id"] as? String }, ["aa-00-00-00-00-09"])
            XCTAssertEqual(out.map { $0["kind"] as? String }, ["headset"])
        }
    }

    func testChargingArrivesInTheReading() {
        // Wie von IOKit: eine Zahl, kein Swift-Bool.
        let list = [source("Combined", 40, more: ["Is Charging": NSNumber(value: 1)])].compactMap(P.Accessory.init)
        XCTAssertEqual(P.readings(known: [], accessories: list).first?["charging"] as? Bool, true)
    }

    /// Gemessen bei geschlossenem Case: die Ohrhörer laden aus dem Case und
    /// stehen weiter in der Zubehörliste, `system_profiler` führt sie als nicht
    /// verbunden.
    func testEarbudsInTheClosedCaseAreNotListed() {
        var buds = P.Accessory(name: "Pods", identifier: "AA-BB-CC-00-00-01", category: "Headphones",
                               percent: 96, charging: true, vendor: 76, product: 1)
        buds.parts = ["left": .init(percent: 96, charging: true), "right": .init(percent: 96, charging: true)]
        var box = P.Accessory(name: "Pods Case", identifier: "CASE", category: "Audio Battery Case",
                              percent: 54, charging: false, vendor: 76, product: 1)
        box.isCase = true
        box.parts = ["case": .init(percent: 54, charging: false)]
        func list(_ key: String) -> [P.Known]? {
            P.parse(Data("""
            {"SPBluetoothDataType":[{"\(key)":[{"Pods":{"device_address":"AA:BB:CC:00:00:01",
            "device_minorType":"Headphones","device_batteryLevelLeft":"96%"}}]}]}
            """.utf8))
        }
        var cold = DeviceMemory()
        XCTAssertTrue(cold.round(fresh: list("device_not_connected"), accessories: [buds, box]).readings.isEmpty)
        var memory = DeviceMemory()
        XCTAssertEqual(memory.round(fresh: list("device_connected"), accessories: [buds, box]).readings.count, 1)
        XCTAssertTrue(memory.round(fresh: list("device_not_connected"), accessories: [buds, box]).readings.isEmpty)
        XCTAssertTrue(memory.round(fresh: nil, carry: true, accessories: [buds, box]).readings.isEmpty)
        XCTAssertEqual(memory.round(fresh: list("device_connected"), accessories: [buds, box]).readings.count, 1)
    }

    func testARunWithoutTheProfilerKeepsDevicesPartsAndIds() {
        let full = [P.Known(name: "Boxen", address: "AA:BB:CC:00:00:02", minor: "Speaker", percent: 40,
                            parts: ["left": .init(percent: 40), "right": .init(percent: 50)])]
        var memory = DeviceMemory()
        let first = memory.round(fresh: full).readings
        let cheap = memory.round(fresh: nil, carry: true).readings
        XCTAssertEqual(cheap as NSArray, first as NSArray)
        XCTAssertTrue(memory.round(fresh: nil).readings.isEmpty, "ohne carry gibt es keine alten Stände")
        _ = memory.round(fresh: [])
        XCTAssertTrue(memory.round(fresh: nil, carry: true).readings.isEmpty)
    }

    func testAPartialRunTakesTheFreshLevelFromEveryCheapSource() {
        let known = [P.Known(name: "MX Master 3", address: "AA:BB:CC:00:00:03", minor: "Mouse", percent: 100),
                     P.Known(name: "Trackpad", address: "AA:BB:CC:00:00:04", percent: 100)]
        var memory = DeviceMemory()
        _ = memory.round(fresh: known)
        func mouse(_ percent: Int, _ charging: Bool) -> P.Accessory {
            P.Accessory(name: "MX Master 3", identifier: "M", category: "Mouse", percent: percent, charging: charging)
        }
        let pad = [P.Registry(name: "Trackpad", address: "aa-bb-cc-00-00-04", percent: 8)]
        for charging in [true, false] {
            let found = memory.round(fresh: nil, carry: true, registry: pad, accessories: [mouse(8, charging)]).readings
            XCTAssertEqual(found.count, 2)
            XCTAssertEqual(found.compactMap { $0["percent"] as? Int }, [8, 8])
            XCTAssertEqual(found.compactMap { $0["charging"] as? Bool }, [charging])
        }
    }

    /// macOS nennt nur das Ganze: ein Paar von `system_profiler`, zu dem es
    /// nicht mehr passt, ist veraltet.
    func testAFresherWholeLevelReplacesAStalePair() {
        let pair = [P.Known(name: "Hörer X", address: "AA:00:00:00:00:07", minor: "Headphones", percent: 78,
                            parts: ["left": .init(percent: 80), "right": .init(percent: 78), "case": .init(percent: 40)])]
        func whole(_ percent: Int) -> [P.Accessory] {
            [P.Accessory(name: "Hörer X", identifier: "AA-00-00-00-00-07", category: "Headphones", percent: percent)]
        }
        var memory = DeviceMemory()
        for fitting in [78, 80] {
            let out = memory.round(fresh: pair, accessories: whole(fitting)).readings
            XCTAssertEqual(out[0]["percent"] as? Int, 78)
            XCTAssertEqual(out[0]["parts"] as? [String: Int], ["left": 80, "right": 78, "case": 40])
        }
        for (fresh, carry) in [(nil, true), (pair, false)] as [([P.Known]?, Bool)] {
            let out = memory.round(fresh: fresh, carry: carry, accessories: whole(15)).readings
            XCTAssertEqual(out[0]["percent"] as? Int, 15)
            XCTAssertEqual(out[0]["parts"] as? [String: Int], ["case": 40])
        }
        // 0 heißt dort „unbekannt“: das Paar bleibt.
        let out = memory.round(fresh: pair, accessories: whole(0)).readings
        XCTAssertEqual(out[0]["percent"] as? Int, 78)
        XCTAssertEqual(out[0]["parts"] as? [String: Int], ["left": 80, "right": 78, "case": 40])
    }

    func testALaggingProfilerIsAskedOnceMoreInBothDirections() {
        func list(_ connected: Bool) -> [P.Known] {
            [P.Known(name: "AirPods", address: "AA:BB:CC:00:00:01", minor: "Headphones", remembered: !connected)]
        }
        func buds(_ charging: Bool) -> [P.Accessory] {
            [P.Accessory(name: "AirPods", identifier: "A", category: "Headphones", percent: 90, charging: charging)]
        }
        var memory = DeviceMemory()
        _ = memory.round(fresh: list(true), accessories: buds(false))
        XCTAssertFalse(memory.again)
        // Ins Case gelegt, `system_profiler` führt sie noch als verbunden.
        XCTAssertEqual(memory.round(fresh: list(true), accessories: buds(true)).readings.count, 1)
        XCTAssertTrue(memory.again)
        XCTAssertTrue(memory.round(fresh: list(false), accessories: buds(true)).readings.isEmpty)
        XCTAssertFalse(memory.again, "nur einmal")
        // Herausgenommen, er führt sie noch als nicht verbunden.
        XCTAssertTrue(memory.round(fresh: list(false), accessories: buds(false)).readings.isEmpty)
        XCTAssertTrue(memory.again)
        XCTAssertEqual(memory.round(fresh: list(true), accessories: buds(false)).readings.count, 1)
        XCTAssertFalse(memory.again)
        // Stimmt er gleich, wird nicht nachgefragt.
        _ = memory.round(fresh: list(false), accessories: buds(true))
        XCTAssertFalse(memory.again)
    }

    func testTheProfilerIsOnlyAskedWhenHeadphonesChange() {
        func buds(_ percent: Int, _ charging: Bool) -> [P.Accessory] {
            [P.Accessory(name: "AirPods", identifier: "A", category: "Headphones", percent: percent, charging: charging)]
        }
        let mouse = P.Accessory(name: "Maus", identifier: "M", category: "Mouse", percent: 10, charging: true)
        var memory = DeviceMemory()
        XCTAssertTrue(memory.outdated([]), "noch nie gefragt")
        _ = memory.round(fresh: nil, asked: true, accessories: buds(50, false))
        XCTAssertFalse(memory.outdated(buds(49, false) + [mouse]))
        XCTAssertTrue(memory.outdated(buds(49, true)))
        XCTAssertTrue(memory.outdated([]))
        _ = memory.round(fresh: nil, carry: true, accessories: buds(49, true))
        XCTAssertTrue(memory.outdated(buds(49, true)), "ein billiger Lauf zählt nicht")
    }

    func testAccessoryNoticesAreGatheredAndALevelAloneWaits() {
        XCTAssertEqual(AccessoryWatch.time(now: 100, last: 99, urgent: true), 101)
        XCTAssertEqual(AccessoryWatch.time(now: 100, last: nil, urgent: false), 101)
        XCTAssertEqual(AccessoryWatch.time(now: 100, last: 90, urgent: false), 150)
        XCTAssertEqual(AccessoryWatch.time(now: 100, last: 10, urgent: false), 101)
    }

    func testSeveralAccessoryNoticesMakeOneRunAndNoneAfterStop() {
        let name = "de.keks.brimsy.test.\(UUID().uuidString)"
        let watch = AccessoryWatch(names: [.init(name: name, urgent: true)])
        var runs = 0
        watch.onDue = { runs += 1 }
        watch.start()
        for _ in 0..<3 { notify_post(name) }
        RunLoop.main.run(until: Date() + 1.6)
        XCTAssertEqual(runs, 1)
        watch.stop()
        notify_post(name)
        RunLoop.main.run(until: Date() + 1.4)
        XCTAssertEqual(runs, 1)
    }

    func testOnlyPresentAccessoriesCount() {
        var d: [String: Any] = ["Type": "Accessory Source", "Name": "Buds", "Current Capacity": 30, "Max Capacity": 60]
        XCTAssertEqual(P.Accessory(d)?.percent, 50)
        d["Is Present"] = false
        XCTAssertNil(P.Accessory(d))
        XCTAssertNil(P.Accessory(["Type": "InternalBattery", "Name": "Akku", "Current Capacity": 1, "Max Capacity": 1]))
    }

    private func hid(_ name: String, _ address: String, _ usages: [[Int]], transport: String = "Bluetooth Low Energy",
                     builtIn: Bool = false) -> P.HID {
        P.HID(name: name, address: address, transport: transport, builtIn: builtIn, usages: usages)
    }

    func testOnlyWirelessInputDevicesAnnounce() {
        XCTAssertTrue(hid("M", "1", [[1, 6], [1, 2]]).announces)
        XCTAssertTrue(hid("C", "1", [[1, 5]], transport: "Bluetooth").announces)
        XCTAssertFalse(hid("R", "1", [[12, 1]]).announces)
        XCTAssertFalse(hid("U", "1", [[1, 2]], transport: "USB").announces)
        XCTAssertFalse(hid("V", "1", [[1, 6]], transport: "Virtual").announces)
        XCTAssertFalse(hid("I", "1", [[1, 2]], builtIn: true).announces)
    }

    func testTheNoticeHasTheIdKindAndBatteryOfThePage() {
        let readings = P.readings(known: known, accessories: accessories, addresses: addresses)
        let both = [[1, 6], [1, 2]]
        let keys = P.notice(hid("Demo Keys", "aa-00-00-00-00-02", both), readings: readings, known: known)
        XCTAssertEqual(keys?["id"] as? String, "aa-00-00-00-00-02")
        XCTAssertEqual(keys?["kind"] as? String, "keyboard")
        XCTAssertEqual(keys?["battery"] as? Int, 50)
        let fresh = P.notice(hid("Pad", "aa-00-00-00-00-09", [[1, 5]]), readings: readings, known: known)
        XCTAssertEqual(fresh?["kind"] as? String, "gamepad")
        XCTAssertNil(fresh?["battery"])
        XCTAssertNil(P.notice(hid("Some Headset", "3", both), readings: [], known: []))
    }

    func testADeviceWithSeveralServicesCountsOnce() {
        var book = GearBook()
        XCTAssertTrue(book.add(1, key: "a"))
        XCTAssertFalse(book.add(2, key: "a"))
        XCTAssertNil(book.remove(1))
        XCTAssertEqual(book.remove(2), "a")
        XCTAssertNil(book.remove(2))
        XCTAssertTrue(book.add(3, key: "a"))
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

extension ServiceTests {
    func testSnipIsAScreenWideWindowOfTheCaptureTool() {
        let screens = [CGSize(width: 2752, height: 1152), CGSize(width: 1920, height: 1080)]
        func window(_ pid: pid_t, _ w: CGFloat, _ h: CGFloat) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowBounds as String: CGRect(x: 0, y: 0, width: w, height: h).dictionaryRepresentation]
        }
        let program: (pid_t) -> String? = { [1: "screencapture", 2: "screencaptureui", 3: "Safari"][$0] }
        func running(_ w: [String: Any]) -> Bool { Snip.running(windows: [w], screens: screens, program: program) }
        XCTAssertTrue(running(window(1, 4672, 1218)), "die Auswahl über beide Bildschirme")
        XCTAssertTrue(running(window(2, 1920, 1080)))
        XCTAssertFalse(running(window(2, 160, 120)), "das Vorschaubild danach")
        XCTAssertFalse(running(window(3, 2752, 1152)), "ein fremdes Fenster")
        XCTAssertFalse(running(window(4, 2752, 1152)), "unbekanntes Programm")
    }
}

extension ServiceTests {
    func testAHelpersResetAndUndoLeaveTheOtherMascotsAlone() {
        func mascots(_ s: [String: Any]) -> [String: String] { s["agent_mascots"] as? [String: String] ?? [:] }
        let before: [String: Any] = ["agent_mascots": ["claude": "cat", "codex": "dog"]]
        let reset = HelperMascot.settings(before, helper: "claude", like: [:])
        XCTAssertEqual(mascots(reset), ["codex": "dog"])
        // Danach bekommt ein anderer eine neue Figur; sie bleibt beim Rückgängig.
        var now = reset
        now["agent_mascots"] = ["codex": "owl", "cursor": "fox"]
        let undone = HelperMascot.settings(now, helper: "claude", like: before)
        XCTAssertEqual(mascots(undone), ["claude": "cat", "codex": "owl", "cursor": "fox"])
    }
}
