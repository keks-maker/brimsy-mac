import Foundation

/// Akkustände aus `system_profiler SPBluetoothDataType -json` und der
/// IORegistry. Reine Rechnung.
enum DeviceParser {
    static func kind(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("mouse") || t.contains("maus") { return "mouse" }
        if t.contains("keyboard") || t.contains("tastatur") { return "keyboard" }
        if t.contains("headphone") || t.contains("headset") || t.contains("airpods") || t.contains("buds") { return "headset" }
        if t.contains("game") || t.contains("controller") { return "gamepad" }
        return "other"
    }

    private static func percent(_ v: Any?) -> Int? {
        if let n = v as? Int { return n }
        guard let s = v as? String else { return nil }
        return Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
    }

    /// Verbundene Geräte mit Akku. Bei Ohrhörern zählt der schwächere.
    static func bluetooth(_ json: Data) -> [[String: Any]] {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let list = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [[String: Any]] = []
        for controller in list {
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let d = value as? [String: Any] else { continue }
                    let parts = ["device_batteryLevelLeft", "device_batteryLevelRight"].compactMap { percent(d[$0]) }
                    guard let level = percent(d["device_batteryLevelMain"]) ?? parts.min() ?? percent(d["device_batteryLevel"]) else { continue }
                    out.append(["id": d["device_address"] as? String ?? name, "name": name,
                                "kind": kind("\(d["device_minorType"] as? String ?? "") \(name)"), "percent": level])
                }
            }
        }
        return out
    }

    /// Ergänzt, was nur die IORegistry kennt (Magic Mouse, Tastatur, Trackpad).
    static func merge(_ a: [[String: Any]], _ b: [[String: Any]]) -> [[String: Any]] {
        let known = Set(a.compactMap { $0["name"] as? String })
        return a + b.filter { !known.contains($0["name"] as? String ?? "") }
    }
}
