import Foundation

/// Geräte und Akkustände aus `system_profiler SPBluetoothDataType -json`, der
/// IORegistry und der Liste der Zubehör-Stromquellen. Reine Rechnung.
enum DeviceParser {
    /// Ein Ohrhörer oder das Ladecase.
    struct Level: Equatable {
        var percent: Int
        var charging: Bool?
    }

    /// Teile eines Geräts unter "left", "right" und "case".
    typealias Parts = [String: Level]

    /// Der Stand des Ganzen, wie im Original: der schwächere Ohrhörer (bei
    /// Gleichstand der nicht ladende); das Case nur, wenn sonst nichts da ist.
    static func whole(_ parts: Parts) -> Level? {
        ["left", "right"].compactMap { parts[$0] }
            .min { ($0.percent, $0.charging == true ? 1 : 0) < ($1.percent, $1.charging == true ? 1 : 0) } ?? parts["case"]
    }

    /// Ein Gerät, wie `system_profiler` es kennt.
    struct Known {
        var name: String
        var address: String?
        var minor = ""
        var vendor: Int?
        var product: Int?
        var percent: Int?
        var parts: Parts = [:]
        /// Nicht verbunden: laut `system_profiler` oder beim letzten Lauf nicht mehr da.
        var remembered = false
    }

    /// Ein Akkustand aus der IORegistry.
    struct Registry {
        var name: String
        var address: String?
        var percent: Int
    }

    /// Der Ladezustand eines Geräts, wie es ihn selbst über Bluetooth sagt.
    struct Charge {
        /// Die Kennung von CoreBluetooth.
        var accessory: String
        var name: String
        var charging: Bool?
    }

    /// Trägt die Ladezustände an den vorhandenen Einträgen ein, neue entstehen
    /// nie. Zugeordnet wird nach der Kennung der Zubehörliste, sonst nach dem
    /// Namen, wenn er auf beiden Seiten genau einmal vorkommt. Im Zweifel nichts.
    static func charged(_ readings: [[String: Any]], _ charges: [Charge]) -> [[String: Any]] {
        var out = readings
        func accessory(_ r: [String: Any]) -> String? { (r["accessory"] as? String)?.uppercased() }
        let known = Set(charges.map { $0.accessory.uppercased() })
        for c in charges {
            guard let charging = c.charging else { continue }
            var same = out.indices.filter { accessory(out[$0]) == c.accessory.uppercased() }
            if same.isEmpty, charges.filter({ $0.name == c.name }).count == 1 {
                same = out.indices.filter { out[$0]["name"] as? String == c.name }
                // Der Eintrag gehört erkennbar einem anderen Gerät.
                if same.count == 1, accessory(out[same[0]]).map(known.contains) == true { same = [] }
            }
            guard same.count == 1 else { continue }
            // Lädt eine der Quellen, lädt das Gerät.
            out[same[0]]["charging"] = charging || out[same[0]]["charging"] as? Bool == true
        }
        return out
    }

    /// Eine Zubehör-Stromquelle (`IOPSCopyPowerSourcesByType`).
    struct Accessory {
        var name: String
        var identifier: String?
        var category = ""
        var percent: Int
        var charging: Bool?
        var vendor: Int?
        var product: Int?
        /// Verbindet Ohrhörer und Case; der Name des Case ist ein anderer.
        var group: String?
        var parts: Parts = [:]
        /// Das Ladecase, nach Angabe der Quelle selbst.
        var isCase = false
        var isAudio: Bool {
            isCase || parts["left"] != nil || parts["right"] != nil || DeviceParser.kind(category) == "headset"
                || category.hasPrefix("Audio") || DeviceParser.kind(name) == "headset"
        }

        init(name: String, identifier: String?, category: String = "", percent: Int,
             charging: Bool? = nil, vendor: Int? = nil, product: Int? = nil) {
            (self.name, self.identifier, self.category, self.percent) = (name, identifier, category, percent)
            (self.charging, self.vendor, self.product) = (charging, vendor, product)
        }

        private static func level(_ d: [String: Any]) -> Level? {
            guard d["Is Present"] as? Bool != false, let now = d["Current Capacity"] as? Int,
                  let full = d["Max Capacity"] as? Int, full > 0 else { return nil }
            return Level(percent: now * 100 / full, charging: d["Is Charging"] as? Bool)
        }

        /// Nil bei allem, was kein vorhandenes Zubehör mit Akkustand ist.
        init?(_ d: [String: Any]) {
            guard d["Type"] as? String == "Accessory Source", let name = d["Name"] as? String,
                  let own = Self.level(d) else { return nil }
            self.init(name: name, identifier: d["Accessory Identifier"] as? String,
                      category: d["Accessory Category"] as? String ?? "", percent: own.percent,
                      charging: own.charging, vendor: d["Vendor ID"] as? Int, product: d["Product ID"] as? Int)
            group = d["Group Identifier"] as? String
            // "Combined" trägt die Ohrhörer unter "Combined Parts".
            for part in [d] + (d["Combined Parts"] as? [[String: Any]] ?? []) {
                let id = (part["Part Identifier"] as? String ?? "").lowercased()
                if ["left", "right", "case"].contains(id) { parts[id] = Self.level(part) }
            }
            isCase = d["Part Identifier"] as? String == "Case" || category == "Audio Battery Case"
            if isCase { parts = ["case": own] }
        }
    }

    /// Ein Eintrag je Gruppe: die Ohrhörer mit ihrem Case. Stand und
    /// Ladezustand kommen nie vom Case, außer es steht allein da.
    static func grouped(_ accessories: [Accessory]) -> [Accessory] {
        var out: [Accessory] = []
        var at: [String: Int] = [:]
        for a in accessories {
            guard let group = a.group else { out.append(a); continue }
            guard let i = at[group] else {
                at[group] = out.count
                out.append(a)
                continue
            }
            let parts = out[i].parts.merging(a.parts) { first, _ in first }
            if out[i].isCase, !a.isCase { out[i] = a }
            out[i].parts = parts
        }
        return out.map { a in
            guard !a.isCase, let level = whole(a.parts.filter { $0.key != "case" }) else { return a }
            var b = a
            (b.percent, b.charging) = (level.percent, level.charging)
            return b
        }
    }

    /// Ein Eingabegerät (`IOHIDDevice`).
    struct HID {
        var name: String
        var address: String?
        var uniqueID: String?
        var vendor: Int?
        var product: Int?
        var transport = ""
        var builtIn = false
        /// Paare aus Usage Page und Usage.
        var usages: [[Int]] = []

        var key: String {
            if let a = address ?? uniqueID, !a.isEmpty { return DeviceParser.normalized(a) }
            return "\(vendor ?? 0):\(product ?? 0):\(name)"
        }

        private func has(_ page: Int, _ list: Set<Int>) -> Bool {
            usages.contains { $0.count == 2 && $0[0] == page && list.contains($0[1]) }
        }
        var isGamepad: Bool { has(1, [4, 5, 8]) }
        private var isMouse: Bool { has(1, [2]) }
        private var isKeyboard: Bool { has(1, [6]) }

        /// Nur Funkgeräte, mit denen man etwas eingibt. Eingebautes, Virtuelles,
        /// USB und reine Fernbedienungen (Tasten eines Kopfhörers) melden sich nicht.
        var announces: Bool {
            !builtIn && transport.hasPrefix("Bluetooth") && (isGamepad || isMouse || isKeyboard || has(13, [4, 5]))
        }

        /// Die Art nach der HID-Usage; nil, wenn sie nicht eindeutig ist (viele
        /// Mäuse melden sich auch als Tastatur).
        var usageKind: String? {
            if isGamepad { return "gamepad" }
            if isMouse != isKeyboard { return isMouse ? "mouse" : "keyboard" }
            return nil
        }
    }

    static func normalized(_ address: String) -> String {
        address.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Nil, wenn der Text keine Geräteadresse ist (etwa eine UUID).
    static func mac(_ text: String) -> String? {
        let hex = normalized(text)
        return hex.count == 12 && hex.allSatisfy(\.isHexDigit) ? hex : nil
    }

    /// Eine Schreibweise für alle Quellen (`aa-bb-cc-dd-ee-ff`, wie die
    /// IORegistry, also wie bisher gespeichert); anderes bleibt, wie es ist.
    static func canonical(_ id: String) -> String {
        guard let hex = mac(id) else { return id }
        return stride(from: 0, to: 12, by: 2).map { String(hex.dropFirst($0).prefix(2)) }.joined(separator: "-")
    }

    static func kind(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("mouse") || t.contains("maus") { return "mouse" }
        if t.contains("keyboard") || t.contains("tastatur") || t.split(separator: " ").contains("keys") { return "keyboard" }
        if ["headphone", "headset", "airpods", "buds", "speaker"].contains(where: t.contains) { return "headset" }
        if t.contains("game") || t.contains("controller") { return "gamepad" }
        return "other"
    }

    /// Angabe von macOS zur Art, sonst Name, sonst HID-Usage; die Kategorie der
    /// Stromquellen ist unzuverlässig und zählt nur, wenn sonst nichts da ist.
    static func kind(minor: String, name: String, usage: String? = nil, category: String = "") -> String {
        for text in [minor, name] {
            if text.lowercased().contains("trackpad") { return "other" }
            let k = kind(text)
            if k != "other" { return k }
        }
        return usage ?? kind(category)
    }

    private static func number(_ v: Any?) -> Int? {
        if let n = v as? Int { return n }
        // macOS schreibt "100 %" auch mit geschütztem Leerzeichen.
        guard let s = (v as? String).map({ String($0.filter { !$0.isWhitespace && $0 != "%" }) }) else { return nil }
        return s.hasPrefix("0x") ? Int(s.dropFirst(2), radix: 16) : Int(s)
    }

    /// Alle verbundenen Geräte, dazu nicht verbundene Kopfhörer (`remembered`). Bei Ohrhörern zählt der schwächere.
    static func connected(_ json: Data) -> [Known] { parse(json) ?? [] }

    /// Nil, wenn die Ausgabe unbrauchbar ist (nicht: nichts verbunden).
    static func parse(_ json: Data) -> [Known]? {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let list = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        var out: [Known] = []
        for controller in list {
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let d = value as? [String: Any] else { continue }
                    var parts: Parts = [:]
                    for (part, field) in [("left", "Left"), ("right", "Right"), ("case", "Case")] {
                        if let n = number(d["device_batteryLevel" + field]) { parts[part] = Level(percent: n) }
                    }
                    out.append(Known(name: name, address: d["device_address"] as? String,
                                     minor: d["device_minorType"] as? String ?? "",
                                     vendor: number(d["device_vendorID"]), product: number(d["device_productID"]),
                                     percent: number(d["device_batteryLevelMain"]) ?? whole(parts.filter { $0.key != "case" })?.percent
                                         ?? number(d["device_batteryLevel"]),
                                     parts: parts))
                }
            }
            // Nur um zu wissen, wer im Case liegt oder woanders verbunden ist.
            for entry in controller["device_not_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let d = value as? [String: Any] else { continue }
                    let minor = d["device_minorType"] as? String ?? ""
                    guard kind(minor: minor, name: name) == "headset" else { continue }
                    out.append(Known(name: name, address: d["device_address"] as? String, minor: minor,
                                     vendor: number(d["device_vendorID"]), product: number(d["device_productID"]),
                                     remembered: true))
                }
            }
        }
        return out
    }

    /// Das bekannte Gerät zu einer Angabe: nach Adresse, sonst nach Hersteller,
    /// Modell und Name, sonst nach dem Namen, jeweils nur wenn eindeutig.
    /// Geräte mit widersprechender Adresse sind nie dasselbe.
    static func find(_ known: [Known], addresses: [String?], vendor: Int? = nil, product: Int? = nil, name: String) -> Int? {
        let wanted = Set(addresses.compactMap { $0.flatMap(mac) })
        if let i = known.firstIndex(where: { $0.address.flatMap(mac).map(wanted.contains) ?? false }) { return i }
        var named = known.indices.filter {
            known[$0].name == name && (wanted.isEmpty || known[$0].address.flatMap(mac) == nil)
        }
        // Verbundene gehen vor: ein früheres gleichnamiges Gerät macht nichts uneindeutig.
        let present = named.filter { !known[$0].remembered }
        if !present.isEmpty { named = present }
        let model = named.filter { vendor != nil && known[$0].vendor == vendor && known[$0].product == product }
        if model.count == 1 { return model[0] }
        return named.count == 1 ? named[0] : nil
    }

    /// Ein Eintrag je Gerät mit Akku. Beim Stand gehen die Stromquellen von macOS
    /// vor, dann die IORegistry, dann `system_profiler`. `id` ist die Adresse in einer Schreibweise,
    /// gleich aus welcher Quelle; `key` dieselbe ohne Trenner.
    /// `addresses`: Kennung einer Stromquelle zu Adresse (Bluetooth LE).
    static func readings(known: [Known], registry: [Registry] = [], accessories: [Accessory] = [],
                         addresses: [String: String] = [:]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var at: [String: Int] = [:]
        /// Hersteller und Modell je Eintrag, für ein Case ohne Ohrhörer.
        var models: [[Int?]] = []
        func add(_ address: String?, _ name: String, _ kind: String, _ percent: Int, _ model: [Int?]) -> Int {
            let id = address.map(canonical) ?? name
            if let i = at[normalized(id)] { return i }
            at[normalized(id)] = out.count
            out.append(["id": id, "key": normalized(id), "name": name, "kind": kind, "percent": percent])
            models.append(model)
            return out.count - 1
        }
        func set(_ parts: Parts, at i: Int) {
            if !parts.isEmpty { out[i]["parts"] = parts.mapValues(\.percent) }
        }

        for k in known where !k.remembered {
            guard let percent = k.percent else { continue }
            let i = add(k.address, k.name, kind(minor: k.minor, name: k.name), percent, [k.vendor, k.product])
            set(k.parts, at: i)
        }
        for r in registry {
            let k = find(known, addresses: [r.address], name: r.name).map { known[$0] }
            let name = k?.name ?? r.name
            let i = add(k?.address ?? r.address, name, kind(minor: k?.minor ?? "", name: name), r.percent, [k?.vendor, k?.product])
            out[i]["percent"] = r.percent
        }
        let sources = grouped(accessories)
        for a in sources where !a.isCase {
            let address = a.identifier.flatMap { addresses[$0] } ?? a.identifier
            let k = find(known, addresses: [address], vendor: a.vendor, product: a.product, name: a.name).map { known[$0] }
            let name = k?.name ?? a.name
            let type = kind(minor: k?.minor ?? "", name: name, category: a.category)
            // Wie im Original zählen nur verbundene Kopfhörer: im Case führt macOS
            // sie weiter als Stromquelle, die aus dem Case lädt.
            if k?.remembered == true, type == "headset" || a.isAudio { continue }
            let i = add(k?.address ?? address, name, type, a.percent, [a.vendor, a.product])
            out[i]["accessory"] = a.identifier
            let buds = a.parts.keys.contains { $0 != "case" }
            // Kennt nur `system_profiler` die Ohrhörer einzeln, bleibt der Stand
            // der schwächere von ihnen, solange das Ganze noch dazu passt.
            let listed = k?.parts.filter { $0.key != "case" }.values.map(\.percent) ?? []
            // 0 gilt dort als unbekannt und verdrängt nichts.
            let fits = !buds && !listed.isEmpty && (a.percent == 0 || (listed.min()!...listed.max()!).contains(a.percent))
            if !fits { out[i]["percent"] = a.percent }
            // Die Stromquellen sind frischer: ihre Ohrhörer ersetzen die anderen,
            // ein überholtes Paar fällt weg.
            var parts = k?.parts ?? [:]
            if buds || (!fits && !listed.isEmpty) {
                parts = parts.filter { $0.key == "case" }
                out[i]["parts"] = nil
            }
            set(parts.merging(a.parts) { _, new in new }, at: i)
            // Lädt eine der Quellen, lädt das Gerät.
            if let charging = a.charging { out[i]["charging"] = charging || out[i]["charging"] as? Bool == true }
        }
        // Ein Case allein ist kein Gerät; es ergänzt nur seine Ohrhörer.
        for a in sources where a.isCase {
            let same = models.indices.filter { a.vendor != nil && models[$0] == [a.vendor, a.product] }
            guard same.count == 1, let level = a.parts["case"] else { continue }
            var parts = out[same[0]]["parts"] as? [String: Int] ?? [:]
            parts["case"] = level.percent
            out[same[0]]["parts"] = parts
        }
        return out
    }

    /// Die Verbindungsmeldung eines Eingabegeräts, mit derselben `id` wie auf der
    /// Geräteseite. Nil für Kopfhörer: die meldet der Ton.
    static func notice(_ device: HID, readings: [[String: Any]], known: [Known]) -> [String: Any]? {
        let k = find(known, addresses: [device.address], vendor: device.vendor, product: device.product, name: device.name)
            .map { known[$0] }
        let key = k?.address.map(normalized) ?? device.key
        let reading = readings.first { $0["key"] as? String == key }
        let name = k?.name ?? device.name
        let kind = reading?["kind"] as? String ?? self.kind(minor: k?.minor ?? "", name: name, usage: device.usageKind)
        // Ohne Angabe von macOS entscheidet die eindeutige HID-Usage.
        let resolved = kind == "other" && !name.lowercased().contains("trackpad") ? device.usageKind ?? kind : kind
        guard resolved != "headset", !name.isEmpty else { return nil }
        var out: [String: Any] = ["cmd": "gear", "connected": true, "name": name, "kind": resolved,
                                  "id": reading?["id"] as? String ?? (k?.address ?? device.address).map(canonical) ?? device.uniqueID ?? name]
        out["battery"] = reading?["percent"]
        return out
    }

    /// Verbundene Geräte mit Akku, nur aus `system_profiler`.
    static func bluetooth(_ json: Data) -> [[String: Any]] { readings(known: connected(json)) }
}

/// Was einmal über ein Gerät bekannt war (Name, Art, Zuordnung der Kennung),
/// damit eine ausgefallene Quelle nichts umbenennt. Akkustände merkt es nicht.
struct DeviceMemory {
    private var known: [String: DeviceParser.Known] = [:]
    private var addresses: [String: String] = [:]
    /// Verbunden beim letzten brauchbaren Lauf von `system_profiler`.
    private var present: Set<String> = []
    /// Stände dieses Laufs, für Läufe ohne `system_profiler`.
    private var levels: [String: (percent: Int?, parts: DeviceParser.Parts)] = [:]
    /// Die Kopfhörer-Stromquellen beim letzten Aufruf von `system_profiler`.
    private var asked: Set<String>?
    /// Die Kopfhörer, die er dabei als verbunden führte.
    private var headsets: Set<String> = []
    /// Kopfhörer oder Case haben sich geändert, `system_profiler` noch nicht:
    /// er hinkt nach und wird genau einmal nachgefragt.
    private(set) var again = false

    /// Anwesenheit und Laden der Kopfhörer und Cases, ohne Stände.
    private static func audio(_ accessories: [DeviceParser.Accessory]) -> Set<String> {
        Set(accessories.filter(\.isAudio).map {
            "\($0.identifier ?? $0.name)|\($0.isCase)|\($0.charging == true)"
        })
    }

    func outdated(_ accessories: [DeviceParser.Accessory]) -> Bool {
        asked != Self.audio(accessories)
    }

    /// `fresh`: die Geräte von `system_profiler`, nil, wenn nicht gefragt oder
    /// ohne brauchbare Antwort. `asked`: er wurde gefragt. `carry`: seine letzten
    /// Stände gelten weiter, damit ein Lauf ohne ihn kein Gerät verliert.
    mutating func round(fresh: [DeviceParser.Known]?, asked profiler: Bool? = nil, carry: Bool = false, registry: [DeviceParser.Registry] = [],
                        accessories: [DeviceParser.Accessory] = [], addresses new: [String: String] = [:])
        -> (readings: [[String: Any]], known: [DeviceParser.Known]) {
        addresses.merge(new) { _, b in b }
        var all = fresh ?? []
        again = false
        if profiler ?? (fresh != nil) {
            let now = Self.audio(accessories)
            let listed = fresh.map { list in
                Set(list.filter { !$0.remembered && DeviceParser.kind(minor: $0.minor, name: $0.name) == "headset" }
                    .compactMap { $0.address.flatMap(DeviceParser.mac) })
            } ?? headsets
            again = now != (asked ?? []) && listed == headsets
            (asked, headsets) = (now, listed)
        }
        var seen = Set<String>()
        var connected = Set<String>()
        if fresh != nil { levels = [:] }
        for device in all {
            guard let key = device.address.flatMap(DeviceParser.mac) else { continue }
            seen.insert(key)
            if !device.remembered {
                connected.insert(key)
                levels[key] = (device.percent, device.parts)
            }
            var kept = device
            kept.percent = nil
            kept.parts = [:]
            if kept.minor.isEmpty { kept.minor = known[key]?.minor ?? "" }
            known[key] = kept
        }
        all = all.map { device in
            var d = device
            if d.minor.isEmpty, let key = d.address.flatMap(DeviceParser.mac) { d.minor = known[key]?.minor ?? "" }
            return d
        }
        if fresh != nil { present = connected }
        all += known.filter { !seen.contains($0.key) }.sorted { $0.key < $1.key }.map { key, device in
            var d = device
            d.remembered = !present.contains(key)
            if carry, !d.remembered, let level = levels[key] {
                (d.percent, d.parts) = level
            }
            return d
        }
        for a in accessories {
            guard let uid = a.identifier, addresses[uid] == nil, DeviceParser.mac(uid) == nil,
                  let i = DeviceParser.find(all, addresses: [], vendor: a.vendor, product: a.product, name: a.name),
                  let address = all[i].address else { continue }
            addresses[uid] = address
        }
        return (DeviceParser.readings(known: all, registry: registry, accessories: accessories, addresses: addresses), all)
    }

    func knows(_ address: String?) -> Bool {
        address.flatMap(DeviceParser.mac).map { known[$0] != nil } ?? false
    }
}

/// Welche Geräte da sind: ein Gerät hat oft mehrere HID-Dienste und zählt
/// trotzdem einmal.
struct GearBook {
    private var services: [UInt64: String] = [:]

    /// true beim ersten Dienst eines Geräts.
    mutating func add(_ service: UInt64, key: String) -> Bool {
        guard services[service] == nil else { return false }
        let first = !contains(key)
        services[service] = key
        return first
    }

    /// Das Gerät, wenn sein letzter Dienst gegangen ist.
    mutating func remove(_ service: UInt64) -> String? {
        guard let key = services.removeValue(forKey: service), !contains(key) else { return nil }
        return key
    }

    func contains(_ key: String) -> Bool { services.values.contains(key) }

    mutating func clear() { services = [:] }
}
