import XCTest

private final class FakeRadio: LogiRadio {
    var onPower: (Bool) -> Void = { _ in }
    var onReady: (UUID) -> Void = { _ in }
    var onData: (UUID, Data) -> Void = { _, _ in }
    var onGone: (UUID) -> Void = { _ in }
    var devices: [(id: UUID, name: String)] = []
    var opened: [UUID] = []
    var closed: [UUID] = []
    var sent: [[UInt8]] = []
    func connected() -> [(id: UUID, name: String)] { devices }
    func open(_ id: UUID) { opened.append(id) }
    func send(_ data: Data, to id: UUID) { sent.append([UInt8](data)) }
    func close(_ id: UUID) { closed.append(id) }
}

/// Die Bytes wie an MX Keys und MX Master 3 gemessen.
private func report(_ head: [UInt8]) -> Data {
    Data(head + [UInt8](repeating: 0, count: 18 - head.count))
}

final class LogiChargingTests: XCTestCase {
    private let keys = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let mouse = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    /// Die Antwort auf `question`: ihr Kopf (Index und Funktion mit Software-ID), dann die Werte.
    private func reply(_ question: Data?, _ params: [UInt8]) -> Data {
        let q = [UInt8](question ?? Data([0, 0]))
        return report([q[0], q[1]] + params)
    }

    /// Wie an beiden Geräten gemessen: 0x1004 fehlt, 0x1000 liegt auf `index`
    /// (MX Keys 7, MX Master 3 8), jede Frage zweimal. Gibt die Fragen zurück.
    @discardableResult
    private func ask(_ session: inout LogiSession, index: UInt8 = 7) -> [[UInt8]] {
        var q = session.start()
        var asked = [[UInt8](q)]
        for params: [UInt8] in [[0], [0], [index, 0, 1], [index, 0, 1]] {
            guard let next = session.received(reply(q, params)) else { XCTFail("keine Frage"); return asked }
            q = next
            asked.append([UInt8](q))
        }
        XCTAssertNil(session.received(reply(q, [0x64, 0x32])))
        return asked
    }

    func testTheMeasuredBytesOfBothDevices() {
        for index: UInt8 in [7, 8] {
            var s = LogiSession()
            let asked = ask(&s, index: index)
            XCTAssertEqual(asked.map { Array($0.prefix(4)) },
                           [[0, 0x0A, 0x10, 0x04], [0, 0x0B, 0x10, 0x04], [0, 0x0C, 0x10, 0x00], [0, 0x0D, 0x10, 0x00],
                            [index, 0x0E, 0, 0]])
            XCTAssertEqual(s.charging, false)
            // Ans Kabel: 0 % und "lädt".
            XCTAssertNil(s.received(report([index, 0x00, 0x00, 0x00, 0x01])))
            XCTAssertEqual(s.charging, true)
            // Voll (auch 0 %): wie im Original kein Laden.
            _ = s.received(report([index, 0x00, 0x00, 0x00, 0x03]))
            XCTAssertEqual(s.charging, false)
        }
    }

    func testAForeignRootAnswerNeverBecomesTheBatteryIndex() {
        var s = LogiSession()
        var q: Data? = s.start()
        // Ein anderes Programm bekommt "Index 9" mit unserer Software-ID.
        q = s.received(report([0x00, 0x0A, 0x09]))
        var sent: [[UInt8]] = []
        while let next = q {
            sent.append([UInt8](next))
            XCTAssertNotEqual(next.first, 9, "nichts an den unbestätigten Index")
            q = s.received(reply(next, next.first != 0 ? [0x64, 0x32] : [UInt8](next)[3] == 0x04 ? [0] : [7]))
            XCTAssertLessThan(sent.count, 20)
        }
        XCTAssertNil(s.received(report([0x09, 0x00, 0x00, 0x00, 0x01])))
        XCTAssertEqual(s.charging, false, "Tastenmeldung auf Index 9 ist kein Laden")
        XCTAssertEqual(sent.last?.first, 7)
    }

    func testContradictionsAreRetriedOnlyAFewTimes() {
        var s = LogiSession()
        var q: Data? = s.start()
        var count = 0
        while let next = q, count < 50 {
            count += 1
            q = s.received(reply(next, [UInt8(count)]))
        }
        XCTAssertEqual(count, 6)
        XCTAssertNil(s.charging)
    }

    func testForeignReportsChangeNothing() {
        var s = LogiSession()
        ask(&s)
        for foreign: [UInt8] in [[0x0F, 0x00, 0, 0, 1, 0, 0, 4], [0x09, 0x20, 0x00, 0x50, 0x01], [0x07, 0x03, 0, 0, 1], [0x07]] {
            XCTAssertNil(s.received(Data(foreign)))
            XCTAssertEqual(s.charging, false)
        }
    }

    func testUnifiedBatteryComesFirstAndAnErrorMovesOn() {
        var s = LogiSession()
        var q = s.start()
        q = s.received(reply(q, [0x06]))!
        q = s.received(reply(q, [0x06]))!
        XCTAssertEqual(q.prefix(2), Data([0x06, 0x1C]))
        _ = s.received(reply(q, [0x00, 0x08, 0x02]))
        XCTAssertEqual(s.charging, true)
        q = s.start()
        // Zweimal ein Fehler: 0x1004 fehlt wirklich.
        for _ in 0..<2 {
            let h = [UInt8](q)
            q = s.received(report([0xFF, h[0], h[1], 0x02]))!
        }
        XCTAssertEqual(q.dropFirst(2).prefix(2), Data([0x10, 0x00]))
        q = s.received(reply(q, [0]))!
        XCTAssertNil(s.received(reply(q, [0])), "kein Akku: nichts mehr fragen")
        XCTAssertNil(s.charging)
    }

    func testOffMeansNoBluetoothAtAll() {
        var made = 0
        let logi = LogiCharging { made += 1; return FakeRadio() }
        logi.set(on: false)
        logi.refresh()
        logi.requery()
        XCTAssertEqual(made, 0)
        XCTAssertFalse(MacPrefs().deviceCharging, "ab Werk aus")
    }

    func testOneQuestionThenOnlyNewsAndEverythingIsReleased() {
        let radio = FakeRadio()
        radio.devices = [(keys, "MX Keys")]
        let logi = LogiCharging { radio }
        var changes = 0
        logi.onChange = { changes += 1 }
        logi.set(on: true)
        logi.refresh()
        XCTAssertEqual(radio.opened, [keys])
        radio.onReady(keys)
        answer(radio, state: 0)
        XCTAssertEqual(radio.sent.count, 5)
        XCTAssertEqual(changes, 1)
        radio.onData(keys, report([0x07, 0x00, 0x00, 0x00, 0x01]))
        XCTAssertEqual(logi.marks.first?.charging, true)
        XCTAssertEqual(radio.sent.count, 5)
        // Aufwachen: neu fragen, ohne alten Stand.
        logi.requery()
        XCTAssertEqual(radio.sent.count, 6)
        XCTAssertNil(logi.marks.first?.charging)
        // Gerät weg: freigegeben.
        radio.devices = []
        logi.refresh()
        XCTAssertEqual(radio.closed, [keys])
        XCTAssertTrue(logi.marks.isEmpty)
        radio.devices = [(keys, "MX Keys")]
        logi.refresh()
        logi.set(on: false)
        XCTAssertEqual(radio.closed, [keys, keys])
        XCTAssertTrue(logi.marks.isEmpty)
    }

    func testRefusedOrSwitchedOffBluetoothStaysQuiet() {
        let radio = FakeRadio()
        let logi = LogiCharging { radio }
        var states = 0
        logi.onState = { states += 1 }
        logi.set(on: true)
        radio.onPower(false)
        XCTAssertEqual(states, 1)
        XCTAssertTrue(radio.sent.isEmpty && radio.opened.isEmpty && logi.marks.isEmpty)
        radio.devices = [(mouse, "MX Master 3")]
        radio.onPower(true)
        XCTAssertEqual(radio.opened, [mouse])
    }

    /// Verbunden, erkundet und "lädt".
    private func charging(_ radio: FakeRadio) -> LogiCharging {
        radio.devices = [(keys, "MX Keys")]
        let logi = LogiCharging { radio }
        logi.set(on: true)
        radio.onReady(keys)
        answer(radio)
        XCTAssertEqual(logi.marks.first?.charging, true)
        return logi
    }

    func testEveryLossOfAKnownStateIsTold() {
        let lose: [(LogiCharging, FakeRadio) -> Void] = [
            { _, radio in radio.onGone(self.keys) },
            { logi, radio in radio.devices = []; logi.refresh() },
            { logi, radio in radio.devices = []; logi.requery() },
            { logi, _ in logi.requery() },
        ]
        for (i, loss) in lose.enumerated() {
            let radio = FakeRadio()
            let logi = charging(radio)
            var changes = 0
            logi.onChange = { changes += 1 }
            loss(logi, radio)
            XCTAssertEqual(changes, 1, "Fall \(i)")
            // Ohne bekannten Stand: nichts Neues zu zeigen.
            radio.onGone(keys)
            logi.refresh()
            XCTAssertEqual(changes, 1, "Fall \(i)")
        }
    }

    /// Das Gerät beantwortet jede Frage in ihrer Reihenfolge: 0x1004 fehlt,
    /// 0x1000 liegt auf 7, der Stand ist "lädt".
    private func answer(_ radio: FakeRadio, from: Int = 0, state: UInt8 = 1) {
        var i = from
        while i < radio.sent.count {
            let q = radio.sent[i]
            let params: [UInt8] = q[0] != 0 ? [0, 0, state] : q[3] == 0x04 ? [0] : [7]
            radio.onData(keys, report([q[0], q[1]] + params))
            i += 1
        }
    }

    func testWakingDuringTheSearchDoesNotMixUpAnswers() {
        let radio = FakeRadio()
        radio.devices = [(keys, "MX Keys")]
        let logi = LogiCharging { radio }
        logi.set(on: true)
        radio.onReady(keys)
        logi.requery()
        answer(radio)
        XCTAssertEqual(logi.marks.first?.charging, true)
    }

    func testALostAnswerDoesNotBlockAfterWaking() {
        let radio = FakeRadio()
        radio.devices = [(keys, "MX Keys")]
        let logi = LogiCharging { radio }
        logi.set(on: true)
        radio.onReady(keys)
        logi.requery()
        answer(radio, from: 1)
        XCTAssertEqual(logi.marks.first?.charging, true)
    }

    func testALateDisconnectDoesNotHitTheNewConnection() {
        var h = LogiHandover()
        h.close(keys, connected: true)
        XCTAssertFalse(h.open(keys), "erst die alte Trennung abwarten")
        var end = h.disconnected(keys)
        XCTAssertTrue(!end.lost && end.reconnect)
        XCTAssertTrue(h.open(keys))
        end = h.disconnected(keys)
        XCTAssertTrue(end.lost, "die nächste ist ein echter Verlust")
        // Getrennt, wieder geöffnet, wieder geschlossen: nicht neu verbinden.
        h.close(keys, connected: true)
        _ = h.open(keys)
        h.close(keys, connected: false)
        end = h.disconnected(keys)
        XCTAssertTrue(!end.lost && !end.reconnect)
        // Nie verbunden gewesen: es kommt nichts, also nicht warten.
        h.close(mouse, connected: false)
        XCTAssertTrue(h.open(mouse))
    }

    private func reading(_ name: String, _ accessory: UUID? = nil) -> [String: Any] {
        var r: [String: Any] = ["name": name, "percent": 100]
        r["accessory"] = accessory?.uuidString
        return r
    }

    private func charge(_ id: UUID, _ name: String, _ charging: Bool? = true) -> DeviceParser.Charge {
        .init(accessory: id.uuidString, name: name, charging: charging)
    }

    private func marked(_ readings: [[String: Any]], _ charges: [DeviceParser.Charge]) -> [Bool?] {
        DeviceParser.charged(readings, charges).map { $0["charging"] as? Bool }
    }

    func testAssignmentByIdentifierThenByAnUnambiguousName() {
        let two = [reading("MX Keys", keys), reading("MX Keys", mouse)]
        XCTAssertEqual(marked(two, [charge(mouse, "MX Keys"), charge(keys, "MX Keys", nil)]), [nil, true])
        let other = UUID(), third = UUID()
        XCTAssertEqual(marked(two, [charge(other, "MX Keys")]), [nil, nil], "zwei Einträge: im Zweifel nichts")
        XCTAssertEqual(marked([reading("MX Keys")], [charge(other, "MX Keys"), charge(third, "MX Keys", nil)]), [nil])
        XCTAssertEqual(marked([reading("MX Keys")], [charge(other, "MX Keys")]), [true])
        XCTAssertEqual(marked([reading("Maus", mouse)], [charge(other, "MX Keys")]), [nil])
        XCTAssertEqual(marked([reading("MX Keys", keys)], [charge(other, "MX Keys"), charge(keys, "Alt", nil)]), [nil])
        XCTAssertTrue(DeviceParser.charged([], [charge(keys, "MX Keys")]).isEmpty, "nie ein neuer Eintrag")
    }

    func testChargingKeepsThePercentOfTheOtherSources() {
        let a = DeviceParser.Accessory(name: "MX Keys", identifier: keys.uuidString, percent: 80)
        let readings = DeviceParser.readings(known: [], accessories: [a])
        let out = DeviceParser.charged(readings, [charge(keys, "MX Keys")])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0]["percent"] as? Int, 80)
        XCTAssertEqual(out[0]["charging"] as? Bool, true)
    }
}
