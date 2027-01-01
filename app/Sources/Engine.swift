import AppKit

/// Dünne Hülle um die C-ABI der Brücke.
final class Engine {
    let raw: OpaquePointer
    var onWake: () -> Void = {}

    /// `brimsy_new` braucht einen Zeiger, bevor `self` fertig ist.
    private final class Box { weak var engine: Engine? }
    private let box = Box()

    init(exe: String, lang: String, twelveHours: Bool, now: Double) {
        let ctx = Unmanaged.passRetained(box).toOpaque()
        raw = brimsy_new(exe, lang, twelveHours, now, { ctx in
            let box = Unmanaged<Box>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { box.engine?.onWake() }
        }, { _, text, len, size, weight, tabular, maxW, wrap, w, h in
            let s = String(decoding: UnsafeBufferPointer(start: text, count: len), as: UTF8.self)
            let attrs: [NSAttributedString.Key: Any] = [.font: Renderer.font(CGFloat(size), Int(weight), tabular != 0)]
            let box = CGSize(width: wrap != 0 ? CGFloat(maxW) : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            let r = (s as NSString).boundingRect(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            w!.pointee = Float(min(ceil(r.width), CGFloat(maxW)))
            h!.pointee = Float(ceil(r.height))
        }, ctx)
        box.engine = self
    }

    static var exePath: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    static func live(now: Double) -> Engine {
        let lang = Locale.preferredLanguages.first ?? "en"
        let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        return Engine(exe: exePath, lang: lang, twelveHours: twelve, now: now)
    }

    func listen() -> Bool { brimsy_listen(raw) }
    func watchSnips() { brimsy_set_snip(raw) { Snip.running() } }
    func frame(now: Double, idle: Double, wall: Double = Date().timeIntervalSince1970) -> BrimsyFrame {
        brimsy_frame(raw, now, wall, idle)
    }
    func drawList(_ surface: UInt32) -> BrimsyDrawList { brimsy_draw_list(raw, surface) }
    /// So breit darf die Notch zugeklappt sein.
    /// Auf welchem Bildschirm sie nach einer Änderung bleibt (Index), -1 ohne.
    static func followStay(_ body: [String: Any]) -> Int {
        guard let data = try? JSONSerialization.data(withJSONObject: body), let json = String(data: data, encoding: .utf8) else { return -1 }
        return Int(json.withCString { brimsy_follow_stay($0) })
    }

    func setMaxWidth(_ w: CGFloat) { brimsy_set_max_width(raw, Float(w)) }
    /// Bei Rechtsklick `false`, wenn dort kein Knopf ist.
    @discardableResult
    func pointer(_ event: UInt32, _ p: CGPoint = .zero) -> Bool {
        brimsy_pointer(raw, event, Float(p.x), Float(p.y))
    }
    func swipe(forward: Bool) { brimsy_swipe(raw, forward) }
    func inputActivity() { brimsy_input_activity(raw) }
    func preview(kind: String, tint: String, state: UInt32, t: Double) { brimsy_preview(raw, kind, tint, state, t) }

    func setScreen(_ w: CGFloat, _ h: CGFloat, _ scale: CGFloat) {
        brimsy_set_screen(raw, Float(w), Float(h), Float(scale))
    }

    func putImage(_ kind: String, _ key: String, _ w: Int, _ h: Int, _ pixels: [UInt8]) {
        pixels.withUnsafeBufferPointer { brimsy_put_image(raw, kind, key, UInt32(w), UInt32(h), $0.baseAddress) }
    }

    private var images: [UInt64: CGImage] = [:]

    /// Das `n`-te Bild der Befehlsliste `surface`.
    func image(_ surface: UInt32, _ n: Int) -> CGImage? {
        var id: UInt64 = 0, w: UInt32 = 0, h: UInt32 = 0
        guard let pixels = brimsy_image(raw, surface, UInt32(n), &id, &w, &h) else { return nil }
        if let found = images[id] { return found }
        let made = Images.cgImage(width: Int(w), height: Int(h), pixels: pixels)
        if images.count > 200 { images = [:] }
        images[id] = made
        return made
    }

    func draw(_ surface: UInt32, in ctx: CGContext) {
        Renderer.draw(drawList(surface), in: ctx) { [unowned self] n in image(surface, n) }
    }

    /// Die Aufträge der Brücke seit dem letzten Mal.
    func requests() -> [[String: Any]] {
        guard let c = brimsy_requests(raw) else { return [] }
        defer { brimsy_string_free(c) }
        let data = Data(String(cString: c).utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    /// Der Inhalt der Einstellungsdatei.
    func exportSettings() -> String {
        guard let c = brimsy_settings_export(raw) else { return "" }
        defer { brimsy_string_free(c) }
        return String(cString: c)
    }

    /// Lädt eine Einstellungsdatei; zurück, was daraus wurde ("loaded", …).
    func importSettings(_ data: Data) -> String {
        let answer = data.withUnsafeBytes { brimsy_settings_import(raw, $0.bindMemory(to: UInt8.self).baseAddress, data.count) }
        guard let c = answer else { return "not_read" }
        defer { brimsy_string_free(c) }
        return String(cString: c)
    }

    func startCalendars() { brimsy_calendars_start(raw) }

    /// 0 eingetragen, 1 keine Adresse, 2 nicht https, 3 schon da, 4 voll, 5 ohne
    /// Schlüssel. Die
    /// Adresse geht nur hier durch, nicht als Befehl.
    func addCalendar(_ address: String) -> Int32 {
        var text = address
        return text.withUTF8 { brimsy_calendar_add(raw, $0.baseAddress, $0.count) }
    }

    func command(_ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        brimsy_command(raw, String(decoding: data, as: UTF8.self))
    }

    func state() -> [String: Any] {
        guard let c = brimsy_state(raw) else { return [:] }
        defer { brimsy_string_free(c) }
        let data = Data(String(cString: c).utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Was gerade zu sehen ist, für `--selftest`.
    func probe() -> [String: Any] {
        guard let c = brimsy_probe(raw) else { return [:] }
        defer { brimsy_string_free(c) }
        let data = Data(String(cString: c).utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
