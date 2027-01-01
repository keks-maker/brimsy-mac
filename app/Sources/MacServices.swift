import AppKit

/// Verbindet die Mac-Dienste mit der Brücke: Meldungen als Befehle hinein,
/// Aufträge der Brücke heraus. Was abgeschaltet ist, läuft nicht.
final class MacServices {
    let engine: Engine
    var changed: () -> Void = {}
    var updateCheck: () -> Void = {}
    var updateInstall: () -> Void = {}
    /// Zum Ziehen hinaus: Pfade und Karten.
    var drag: ([String], [Int]) -> Void = { _, _ in }
    var dragAccepted: (Bool) -> Void = { _ in }
    /// Der Knopf auf der Seite der Zwischenablage.
    var enableClipboard: () -> Void = {}
    /// Aufträge zum Terminal (`terminal_…`).
    var terminal: ([String: Any]) -> Void = { _ in }
    /// Aufträge zum Bildschirmwechsel (`follow_…`).
    var follow: ([String: Any]) -> Void = { _ in }
    let calendar = CalendarService()
    let downloads = DownloadsWatch()
    let fileDrag = FileDragWatch()
    /// Der Zeiger in den Maßen der Notch; die Figur folgt ihm.
    var dragPoint: () -> CGPoint? = { nil }

    let media = MediaService()
    let audio = AudioService()
    private let power = PowerService()
    let network = NetworkService()
    private let brightness = BrightnessService()
    private let caps = CapsLockService()
    let calls = CallWatch()
    /// Die Tests setzen ein nachgestelltes ein.
    var microphone = Microphone() {
        didSet { wireMicrophone() }
    }
    private let devices = DeviceService()
    lazy var gear = GearService(devices: devices)
    private let accessories = AccessoryWatch()
    private var devicePage = false
    private let logi = LogiCharging { LogiBluetooth() }
    private lazy var clipboard = ClipboardService(pasteboard: ClipboardService.configured) { [unowned self] in
        URL(fileURLWithPath: engine.state()["clips_dir"] as? String ?? NSTemporaryDirectory())
    }
    let screenshots = ScreenshotWatch()
    private var agendaDays: (Any?, Any?)?
    /// Beim Rendern der Bilder läuft kein Dienst.
    static var offline = false
    /// Für den Selbsttest: was zum Fenster verlangt wird, und ob es eines gibt.
    static var windowProbe: (([String: Any]) -> Void)?
    static var reachProbe: (([String: Any]) -> Bool)?

    init(engine: Engine) {
        self.engine = engine
        media.onSession = { [weak self] s in self?.send(["cmd": "media", "session": s ?? NSNull()]) }
        media.onPlayers = { [weak self] p in self?.send(p.merging(["cmd": "players"]) { a, _ in a }) }
        media.onArtwork = { [weak self] key, data in
            guard let image = Images.cgImage(data) else { return }
            self?.put("art", key, image, side: 256)
        }
        audio.onVolume = { [weak self] v, m in self?.send(["cmd": "volume", "level": v, "muted": m]) }
        audio.onHeadphones = { [weak self] name, wireless in self?.gear.headphones(name, wireless: wireless) }
        power.onPower = { [weak self] p in self?.send(p.merging(["cmd": "power"]) { a, _ in a }) }
        network.onChange = { [weak self] online, wifi in
            var c: [String: Any] = ["cmd": "network", "online": online]
            if wifi { c["wifi"] = "Wi-Fi" }
            self?.send(c)
        }
        brightness.onBrightness = { [weak self] n in self?.send(["cmd": "brightness", "level": n]) }
        caps.onCaps = { [weak self] on in self?.send(["cmd": "capslock", "on": on]) }
        wireMicrophone()
        fileDrag.onDrag = { [weak self] on in
            var c: [String: Any] = ["cmd": "carry", "on": on]
            if on, let p = self?.dragPoint() { c["x"] = p.x; c["y"] = p.y }
            self?.send(c)
        }
        calls.onChange = { [weak self] camera, mic, first in
            self?.send(["cmd": "in_use", "camera": camera, "mic": mic, "first": first])
        }
        clipboard.onText = { [weak self] s in self?.send(["cmd": "clip_text", "text": s]) }
        screenshots.onShot = { [weak self] file in self?.photograph(file) }
        screenshots.onAccess = { [weak self] in
            NotificationCenter.default.post(name: MacServices.screenshotsChanged, object: nil)
            self?.changed()
        }
        clipboard.onImage = { [weak self] w, h, hash, name in
            self?.send(["cmd": "clip_image", "w": w, "h": h, "hash": hash, "name": name])
        }
        devices.onReadings = { [weak self] r in
            guard let self, devicePage else { return }
            send(["cmd": "devices", "readings": DeviceParser.charged(r, logi.marks)])
        }
        gear.onNotice = { [weak self] notice in
            self?.send(notice)
            self?.logi.refresh()
        }
        accessories.onDue = { [weak self] in
            self?.logi.refresh()
            self?.devices.update()
        }
        logi.onChange = { [weak self] in self?.devices.update() }
        logi.onState = { NotificationCenter.default.post(name: MacServices.bluetoothChanged, object: nil) }
        downloads.onStart = { [weak self] dir in self?.send(["cmd": "downloads_watch", "dir": dir]) }
        downloads.onChange = { [weak self] in self?.send(["cmd": "downloads_changed"]) }
        downloads.onStop = { [weak self] in self?.send(["cmd": "downloads_watch"]) }
        calendar.onEvents = { [weak self] e in self?.send(["cmd": "agenda", "events": e]) }
        calendar.onChange = { [weak self] in
            self?.send(["cmd": "mac_calendar_changed"])
            self?.run()
            if let d = self?.agendaDays { self?.calendar.events(from: d.0, to: d.1) }
        }
    }

    private func wireMicrophone() {
        microphone.onChange = { [weak self] cause in self?.sendMicrophone(cause) }
    }

    private func sendMicrophone(_ cause: String) {
        send(["cmd": "mic", "cause": cause, "muted": microphone.muted()])
    }

    static let bluetoothChanged = Notification.Name("de.keks.brimsy.bluetooth")

    static let screenshotsChanged = Notification.Name("de.keks.brimsy.screenshots")

    /// Der Mac ist aufgewacht: was gemeldet wurde, kann überholt sein.
    func woke() {
        logi.requery()
    }

    func send(_ command: [String: Any]) {
        engine.command(command)
        changed()
    }

    private func put(_ kind: String, _ key: String, _ image: CGImage, side: Int) {
        guard let p = Images.pixels(image, maxSide: side) else { return }
        engine.putImage(kind, key, p.w, p.h, p.data)
        changed()
    }

    /// Das große Symbol einer App; die Bridge verkleinert es selbst auf die
    /// Pixel, in denen sie es zeichnet. Ohne eines bleibt der Anfangsbuchstabe.
    private func appIcon(_ key: String, app: String, px: Int) {
        var box = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app),
              let image = NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &box, context: nil, hints: nil)
        else { return }
        put("app_icon@\(px)", key, image, side: 256)
    }

    /// Die Verbindungsmeldungen: seit Brimsy 0.9 ein Wort ("All", "Audio",
    /// "Off") unter dem alten Namen "headphones"; ältere Dateien haben Ja/Nein.
    static func gearNewsOn(_ settings: [String: Any]) -> Bool {
        let v = (settings["notices"] as? [String: Any])?["headphones"]
        if let word = v as? String { return word != "Off" }
        return v as? Bool ?? false
    }

    /// Dienste nach den Einstellungen an- und abschalten.
    func sync(_ prefs: MacPrefs) {
        if Self.offline { return }
        let state = engine.state()
        let settings = state["settings"] as? [String: Any] ?? [:]
        let flag = { (path: String) -> Bool in
            var v: Any? = settings
            for k in path.split(separator: ".") { v = (v as? [String: Any])?[String(k)] }
            return v as? Bool ?? false
        }
        media.appleScript = prefs.musicControl
        if calendar.enabled != prefs.calendar {
            calendar.enabled = prefs.calendar
            engine.command(["cmd": "mac_calendar_changed"])
        }
        let toggle = { (on: Bool, start: () -> Void, stop: () -> Void) in on ? start() : stop() }
        let music = flag("pages.music")
        // Auch die zugeklappte Notch zeigt, was spielt, ohne die Seite Musik.
        let listens = music || ["equalizer", "closed_cover", "closed_music"].contains(where: flag)
        toggle(listens && !Measure.fakeMusic, media.start, media.stop)
        toggle(flag("huds.volume") || MacServices.gearNewsOn(settings) || music, audio.start, audio.stop)
        power.start()
        devicePage = flag("pages.devices")
        devices.follows = devicePage
        toggle(MacServices.gearNewsOn(settings) || devicePage, gear.start, gear.stop)
        toggle(devicePage, accessories.start, accessories.stop)
        logi.set(on: devicePage && prefs.deviceCharging)
        toggle(flag("notices.network"), network.start, network.stop)
        toggle(flag("shelf_downloads") && flag("pages.shelf"), downloads.start, downloads.stop)
        toggle(flag("shelf_hint") && flag("pages.shelf"), fileDrag.start, fileDrag.stop)
        toggle(flag("huds.brightness"), brightness.start, brightness.stop)
        toggle(flag("huds.caps_lock"), caps.start, caps.stop)
        // Kamera und Mikrofon nur, solange der Punkt oder die Figur darauf
        // achten sollen.
        let notices = (state["antics"] as? [String: Any])?["calls"] as? Bool ?? false
        toggle(flag("in_use_dot") || flag("mascot") && notices, calls.start) {
            guard calls.running else { return }
            calls.stop()
            engine.command(["cmd": "in_use", "camera": false, "mic": false, "first": true])
        }
        // Wie das Mikrofon steht: für den Punkt, und für die Anzeige, wenn es
        // jemand anders umschaltet.
        let ear = flag("in_use_dot") || flag("huds.microphone")
        if ear != microphone.listening {
            microphone.listen(ear)
            if ear { engine.command(["cmd": "mic", "cause": "read", "muted": microphone.muted()]) }
        }
        clipboard.keepImages = flag("clip_images")
        let clips = flag("pages.clipboard") && prefs.clipboard
        engine.command(["cmd": "clip_enabled", "on": clips])
        toggle(clips, clipboard.start, clipboard.stop)
        // Das Foto ist eine Datei: weder „Kopien mitlesen“ noch die Seite
        // Zwischenablage braucht es.
        let photo = prefs.screenshots && flag("snip_notice")
        toggle(photo, screenshots.start, screenshots.stop)
        // Was die Tour über diesen Mac wissen muss.
        engine.command(["cmd": "tour_setup", "trackpad": DimWindow.hasTrackpad, "snips": photo])
        run()
    }

    /// Beim Beenden: den Adapter-Prozess nicht zurücklassen.
    func stop() {
        engine.command(["cmd": "quit"])
        media.stop()
        audio.stop()
        calls.stop()
        microphone.listen(false)
        gear.stop()
        accessories.stop()
        logi.set(on: false)
        downloads.stop()
        fileDrag.stop()
        clipboard.stop()
        screenshots.stop()
    }

    /// Ein neues Bildschirmfoto: seine Kopie zu den kopierten Bildern und die
    /// Meldung. Gelesen wird abseits des Hauptfadens.
    func photograph(_ file: URL, done: @escaping () -> Void = {}) {
        let dir = URL(fileURLWithPath: engine.state()["clips_dir"] as? String ?? NSTemporaryDirectory())
        let folder = FileManager.default.displayName(atPath: file.deletingLastPathComponent().path)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, screenshots] in
            let data = (try? Data(contentsOf: file)).flatMap { screenshots.isNew($0) ? $0 : nil }
            let kept = data.flatMap { ClipboardService.keepShot($0, in: dir) }
            DispatchQueue.main.async {
                if let kept {
                    self?.send(["cmd": "snip", "w": kept.width, "h": kept.height, "hash": kept.hash,
                                "name": kept.name, "path": file.path, "folder": folder])
                }
                done()
            }
        }
    }

    /// Die Aufträge der Brücke ausführen.
    func run() {
        for r in engine.requests() { perform(r) }
    }

    private func perform(_ r: [String: Any]) {
        let paths = r["paths"] as? [String] ?? []
        switch r["do"] as? String ?? "" {
        case "media": media.send(r["cmd"] as? String ?? "", seconds: r["s"] as? Double ?? 0, pid: r["pid"] as? Int)
        case "media_art": media.resendArtwork(pid: r["pid"] as? Int ?? 0)
        case "app_icon": appIcon(r["key"] as? String ?? "", app: r["app"] as? String ?? "", px: r["px"] as? Int ?? 64)
        case "volume": audio.setVolume(Float(r["level"] as? Double ?? 0))
        case "mic_press": send(["cmd": "mic_press", "muted": microphone.muted()])
        case "mic_set":
            microphone.set(muted: r["muted"] as? Bool ?? false)
            // Was wirklich daraus wurde, nicht was verlangt war.
            sendMicrophone("asked")
        case "mute": audio.setMuted(r["on"] as? Bool ?? false)
        case "copy_text": clipboard.copy(text: r["text"] as? String ?? "")
        case "copy_images": clipboard.copy(images: paths)
        case "reveal":
            guard !MacServices.offline else { break }
            NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
        case "ocr":
            let id = r["id"] as? Int ?? 0
            // Wird inzwischen etwas anderes kopiert, bleibt es dort.
            let before = clipboard.changes
            TextReader.lines(r["path"] as? String ?? "") { [weak self] lines in
                var answer: [String: Any] = ["cmd": "text_read", "id": id, "copied": self?.clipboard.changes != before]
                if let lines { answer["lines"] = lines }
                self?.send(answer)
            }
        case "open": NSWorkspace.shared.open(URL(fileURLWithPath: r["path"] as? String ?? ""))
        case "show_app":
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: r["app"] as? String ?? "") {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        case "thumbs":
            let px = r["px"] as? Int ?? 128
            for path in paths {
                ShelfService.thumbnail(path, px: px) { [weak self] image in self?.put("thumb", path, image, side: px) }
            }
        case "stat": send(["cmd": "shelf_stat", "items": ShelfService.stat(paths)])
        case "drag": drag(paths, r["ids"] as? [Int] ?? [])
        case "drag_accept": dragAccepted(r["ok"] as? Bool ?? false)
        case "sound": Sounds.play(r["path"] as? String ?? "")
        case "login":
            LoginItem.set(r["on"] as? Bool ?? false)
            send(["cmd": "login_state", "on": LoginItem.enabled])
        case "shelf_menu": ShelfMenu.show(r["path"] as? String ?? "", lang: engine.state()["lang"] as? String ?? "En")
        case "devices":
            guard !MacServices.offline else { break }
            devices.refresh()
        case "clip_on": enableClipboard()
        case "follow_wait", "follow_step", "follow_look", "follow_move": follow(r)
        case "terminal_open", "terminal_close", "terminal_lock", "terminal_rex": terminal(r)
        case "update_check": updateCheck()
        case "update_install": updateInstall()
        case "agent_window":
            if let probe = MacServices.windowProbe { probe(r) }
            guard !MacServices.offline else { break }
            let fallback = r["fallback"] as? Bool ?? true
            AgentWindow.open(r) { [weak self] found in
                // Die Meldung fällt auf die Agenten-Seite zurück; Knopf und
                // Figur sehen nach, wohin es noch führt.
                if !found { DispatchQueue.main.async { self?.send(["cmd": fallback ? "agents_page" : "doors_look"]) } }
            }
        case "agent_doors":
            // Ohne Fenster wird nur gefragt, wenn eine Prüfung antwortet.
            guard let reaches = MacServices.reachProbe ?? (MacServices.offline ? nil : AgentWindow.leadsSomewhere) else { break }
            let ways = r["sessions"] as? [[String: Any]] ?? []
            let open = ways.filter(reaches).compactMap { $0["session"] as? String }
            send(["cmd": "doors", "sessions": open])
        case "agenda":
            agendaDays = (r["from"], r["to"])
            calendar.events(from: r["from"], to: r["to"])
        case "upcoming": send(["cmd": "upcoming", "events": calendar.upcoming(from: r["from"], to: r["to"])])
        default: break
        }
    }
}

/// Die Töne der Meldungen: Dateien, die die Brücke schreibt.
protocol Playable: AnyObject {
    @discardableResult func play() -> Bool
    @discardableResult func stop() -> Bool
}

extension NSSound: Playable {}

enum Sounds {
    private static var playing: [String: NSSound] = [:]

    static func play(_ path: String) {
        if MacServices.offline { return }
        let sound = playing[path] ?? NSSound(contentsOfFile: path, byReference: false)
        playing[path] = sound
        if let sound { start(sound) }
    }

    private static weak var current: Playable?

    /// Ein neuer Ton bricht den laufenden ab, wie im Original.
    static func start(_ sound: Playable) {
        current?.stop()
        sound.stop()
        sound.play()
        current = sound
    }
}

/// Das Menü einer Karte der Ablage.
final class ShelfMenu: NSObject {
    private static let shared = ShelfMenu()
    private var path = ""

    static func show(_ path: String, lang: String) {
        shared.path = path
        let menu = NSMenu()
        let rusty = RustyFiles.appURL != nil
        menu.addItem(withTitle: L10n.text(lang, "Öffnen", "Open"), action: #selector(open), keyEquivalent: "").target = shared
        let title = rusty ? L10n.text(lang, "In Rusty Files zeigen", "Show in Rusty Files")
            : L10n.text(lang, "Im Finder zeigen", "Show in Finder")
        menu.addItem(withTitle: title, action: #selector(reveal), keyEquivalent: "").target = shared
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func open() { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    @objc private func reveal() { RustyFiles.reveal(path) }
}
