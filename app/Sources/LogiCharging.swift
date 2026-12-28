import Foundation

/// Der Ladezustand von Logitech-Geräten, die direkt per Bluetooth LE verbunden
/// sind: HID++ auf Logitechs eigenem Merkmal, nur lesend. Die Berichte baut und
/// liest `core` (Brücke). Gefragt wird einmal, danach kommen nur Meldungen.

/// Das Gespräch mit einem Gerät.
struct LogiSession {
    /// Zuerst 0x1004, dann 0x1000, wie im Original.
    private static let features: [UInt16] = [0x1004, 0x1000]
    private static let unified: UInt16 = 0x1004

    private var asked: [UInt8]?
    /// Software-ID der nächsten Frage (0x0A bis 0x0F), bei jeder eine andere:
    /// so zählt keine Antwort auf eine frühere.
    private var sw: UInt8 = 0x0A
    /// Die erste Antwort auf "wo liegt der Akku?". Erst eine zweite gleiche gilt:
    /// auf dem Kanal fragen auch andere Programme, und an einen falschen Index
    /// darf nichts gehen.
    private var first: UInt8?
    private var contradictions = 0
    private var candidate = 0
    private var feature: (id: UInt16, index: UInt8)?
    /// Nil, solange oder wenn das Gerät nichts Brauchbares sagt.
    private(set) var charging: Bool?

    /// Die erste Anfrage.
    mutating func start() -> Data {
        let next = sw
        self = LogiSession()
        sw = next
        return find()
    }

    /// Ein Bericht vom Gerät; zurück kommt die nächste Anfrage, falls eine fällig ist.
    /// Was weder unsere Antwort noch eine Meldung zum Akku ist, fällt weg.
    mutating func received(_ data: Data) -> Data? {
        let report = data.withUnsafeBytes { raw -> BrimsyHidpp in
            let bytes = raw.bindMemory(to: UInt8.self).baseAddress
            guard let asked else { return brimsy_hidpp_read(bytes, raw.count, nil) }
            return brimsy_hidpp_read(bytes, raw.count, asked)
        }
        switch report.kind {
        case 1 where feature == nil:
            asked = nil
            return located(report.params.0)
        case 1, 2:
            guard let feature, report.index == feature.index else { return nil }
            if report.kind == 1 { asked = nil }
            var params = [report.params.0, report.params.1, report.params.2]
            let state = brimsy_hidpp_charging(feature.id, &params)
            charging = state < 0 ? nil : state == 1
            return nil
        case 3:
            asked = nil
            return feature == nil ? located(0) : nil
        default:
            return nil
        }
    }

    /// Eine Antwort zum Index des Merkmals, 0 heißt: fehlt.
    private mutating func located(_ index: UInt8) -> Data? {
        guard let before = first else {
            first = index
            return find()
        }
        first = nil
        guard before == index else {
            // Zweimal neu versuchen, dann bleibt das Gerät bis zum nächsten Anlass still.
            guard contradictions < 2 else { return nil }
            contradictions += 1
            return find()
        }
        guard index != 0 else { return next() }
        let id = Self.features[candidate]
        feature = (id, index)
        return ask { brimsy_hidpp_status(id, index, $1, $0) }
    }

    private mutating func next() -> Data? {
        candidate += 1
        return candidate < Self.features.count ? find() : nil
    }

    private mutating func find() -> Data {
        let id = Self.features[candidate]
        return ask { brimsy_hidpp_find(id, $1, $0) }
    }

    private mutating func ask(_ build: (UnsafeMutablePointer<UInt8>, UInt8) -> Void) -> Data {
        var packet = [UInt8](repeating: 0, count: 18)
        let id = sw
        sw = id == 0x0F ? 0x0A : id + 1
        packet.withUnsafeMutableBufferPointer { build($0.baseAddress!, id) }
        asked = packet
        return Data(packet)
    }
}

/// Ein selbst getrenntes Gerät kann gleich wieder gebraucht werden, seine
/// Trennung meldet sich aber erst später. Bis dahin wird nicht neu verbunden,
/// damit die alte Meldung nicht die neue Verbindung trifft.
struct LogiHandover {
    private var closing: Set<UUID> = []
    private var waiting: Set<UUID> = []

    /// `connected`: nur dann meldet sich die Trennung sicher noch.
    mutating func close(_ id: UUID, connected: Bool) {
        waiting.remove(id)
        if connected { closing.insert(id) }
    }

    /// True: jetzt verbinden.
    mutating func open(_ id: UUID) -> Bool {
        guard closing.contains(id) else { return true }
        waiting.insert(id)
        return false
    }

    /// Eine Trennung ist gemeldet: unsere eigene (dann gegebenenfalls neu
    /// verbinden) oder ein Verlust.
    mutating func disconnected(_ id: UUID) -> (lost: Bool, reconnect: Bool) {
        guard closing.remove(id) != nil else { return (true, false) }
        return (false, waiting.remove(id) != nil)
    }
}

/// Die Funkstrecke: in der App CoreBluetooth, in den Tests eine Attrappe.
protocol LogiRadio: AnyObject {
    /// Eingeschaltet und erlaubt, oder nicht (mehr).
    var onPower: (Bool) -> Void { get set }
    var onReady: (UUID) -> Void { get set }
    var onData: (UUID, Data) -> Void { get set }
    var onGone: (UUID) -> Void { get set }
    /// Die mit dem Mac verbundenen Geräte mit Logitechs Dienst. Kein Scannen.
    func connected() -> [(id: UUID, name: String)]
    func open(_ id: UUID)
    func send(_ data: Data, to id: UUID)
    /// Gibt nur den Anteil von Brimsy frei, die Verbindung zum Mac bleibt.
    func close(_ id: UUID)
}

/// Welche Geräte gerade laden. Aus heißt: keine Funkstrecke, also auch keine
/// Frage nach der Bluetooth-Berechtigung.
final class LogiCharging {
    /// Ein Ladezustand ist neu oder weggefallen: die Stände noch einmal zeigen.
    var onChange: () -> Void = {}
    /// Bluetooth oder die Berechtigung haben sich geändert.
    var onState: () -> Void = {}

    private struct Link {
        var name: String
        var session = LogiSession()
        var ready = false
    }

    private let make: () -> LogiRadio
    private var radio: LogiRadio?
    private var links: [UUID: Link] = [:]

    init(radio make: @escaping () -> LogiRadio) {
        self.make = make
    }

    /// Alle verbundenen Geräte, auch die ohne Antwort: für die Frage, ob ein
    /// Name eindeutig ist.
    var marks: [DeviceParser.Charge] {
        links.map { DeviceParser.Charge(accessory: $0.key.uuidString, name: $0.value.name, charging: $0.value.session.charging) }
    }

    func set(on: Bool) {
        if on, radio == nil {
            let radio = make()
            radio.onPower = { [weak self] on in self?.power(on) }
            radio.onReady = { [weak self] id in self?.ready(id) }
            radio.onData = { [weak self] id, data in self?.data(data, from: id) }
            radio.onGone = { [weak self] id in self?.gone(id) }
            self.radio = radio
            refresh()
        } else if !on, radio != nil {
            drop()
            radio = nil
        }
    }

    /// Nach Meldungen über Geräte: Neue öffnen, Fehlende freigeben.
    func refresh() {
        guard let radio else { return }
        let found = radio.connected()
        let ids = Set(found.map(\.id))
        var lost = false
        for id in links.keys where !ids.contains(id) {
            radio.close(id)
            if links.removeValue(forKey: id)?.session.charging != nil { lost = true }
        }
        for device in found where links[device.id] == nil {
            links[device.id] = Link(name: device.name)
            radio.open(device.id)
        }
        if lost { onChange() }
    }

    /// Nach dem Aufwachen: neu fragen, was offen ist, und Neue öffnen.
    func requery() {
        for (id, link) in links where link.ready { ready(id) }
        refresh()
    }

    private func power(_ on: Bool) {
        if on { refresh() } else { drop() }
        onState()
    }

    private func drop() {
        let marked = links.values.contains { $0.session.charging != nil }
        links.keys.forEach { radio?.close($0) }
        links = [:]
        if marked { onChange() }
    }

    private func gone(_ id: UUID) {
        if links.removeValue(forKey: id)?.session.charging != nil { onChange() }
    }

    private func ready(_ id: UUID) {
        guard var link = links[id] else { return }
        let known = link.session.charging != nil
        link.ready = true
        let packet = link.session.start()
        links[id] = link
        radio?.send(packet, to: id)
        if known { onChange() }
    }

    private func data(_ data: Data, from id: UUID) {
        guard var link = links[id] else { return }
        let before = link.session.charging
        let packet = link.session.received(data)
        links[id] = link
        if let packet { radio?.send(packet, to: id) }
        if link.session.charging != before { onChange() }
    }
}
