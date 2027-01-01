import AppKit

/// Verbindet Brücke und Fenster: Zeit, Lage, Zeichnen. Ohne Bewegung läuft
/// nichts, nur ein einzelner Zeitgeber auf den nächsten Zeitpunkt.
final class BarController: NSObject, IslandHost {
    let engine: Engine
    /// Jede Änderung der Monitorwahl läuft hier durch.
    var prefs = MacPrefs.load() {
        didSet { if prefs.monitor != oldValue.monitor { syncFollow() } }
    }
    var holdsKeys: Bool { terminal.focused }
    /// `Frame.open_settings`: 1 Einstellungen, 2 KI-Helfer, 3 „Was ist neu“.
    var openSettings: (Int) -> Void = { _ in }
    let services: MacServices
    private var accepted = false

    private let window = BarPanel()
    private lazy var island = IslandView(host: self)
    /// Klicks daneben und Esc, solange die Notch offen ist.
    private var closers: [Any] = []
    private var link: CADisplayLink?
    private var linkFPS: Float = 0
    private var timer: Timer?
    private var monitor: Any?
    private let menuBar = MenuBarWatch()
    private var linkScreen = ""
    private var queued = false
    /// `--selftest` treibt die Zeit selbst (`step`): dann läuft hier nichts
    /// von allein, und kein Fenster kommt nach vorn.
    private(set) var driven = false
    /// Im XCTest-Lauf und im `--selftest` kommt nie ein Fenster nach vorn: es
    /// läge als zweite Notch über der installierten und deckte deren Meldungen zu.
    private var offScreen: Bool { driven || NSClassFromString("XCTestCase") != nil }

    private let dim = DimWindow()
    private let container = NSView()
    private let backdrop = Backdrop()
    private let equalizer = EqualizerView()
    let hotkeys = Hotkeys()
    private lazy var terminal = TerminalController(container: container)
    let rusty = RustyFiles()
    private let language = KeyboardLanguage()
    private let aside = AsideWatch()
    private var appearance: NSKeyValueObservation?
    /// Was die Brücke zuletzt als Hell oder Dunkel bekam (ihre Vorgabe: dunkel).
    private(set) var darkGiven = true
    static let appearanceGiven = Notification.Name("brimsy.appearanceGiven")
    /// Die Einstellungen der Brücke, neu gelesen nur bei einer Änderung.
    private(set) var settings: [String: Any] = [:]
    private var rev: UInt32?
    private var rustyScale: CGFloat = 1
    private var cutout = CGSize.zero
    private var fullscreen = false
    private var appSwitches = 0
    private let follow = FollowWatch()
    /// Der Bildschirm, auf dem sie gerade ist (Kennung).
    private var followHere = ""
    /// Zuletzt an die Brücke gemeldet: Ziel und Ort.
    private var followSeen: [[Int]] = []
    /// Die Wahl beim letzten `syncFollow` (nur zum Prüfen).
    private(set) var followSynced: String?
    private var followTimer: Timer?
    /// Versteckt: der Streifen am oberen Rand, und wer dort zuhört.
    private var edgeZone = CGRect.zero
    private var edgeCutout = false
    private var edgeInside = false
    private var edgeMonitors: [Any] = []

    init(engine: Engine, driven: Bool = false) {
        self.engine = engine
        self.driven = driven
        services = MacServices(engine: engine)
        super.init()
        backdrop.autoresizingMask = [.width, .height]
        island.autoresizingMask = [.width, .height]
        container.addSubview(backdrop)
        container.addSubview(island)
        container.addSubview(equalizer)
        engine.command(["cmd": "eq_layer"])
        window.contentView = container
        setUpTerminal()
        hotkeys.onAction = { [weak self] name in self?.send(["cmd": "action", "name": name]) }
        rusty.onChange = { [weak self] in self?.applyRusty() }
        language.onChange = { [weak self] short, layout in self?.send(["cmd": "language", "short": short, "layout": layout]) }
        aside.onInput = { [weak self] r in self?.send(r.merging(["cmd": "aside_input"]) { a, _ in a }) }
        aside.onLock = { [weak self] r in self?.send(r.merging(["cmd": "aside_lock"]) { a, _ in a }) }
        if !MacServices.offline { engine.watchSnips() }
        engine.onWake = { [weak self] in self?.changed() }
        services.changed = { [weak self] in self?.changed() }
        services.screenshots.known = prefs.screenshotFolder
        services.screenshots.onKnown = { [weak self] folder in
            guard let self, prefs.screenshotFolder != folder else { return }
            prefs.screenshotFolder = folder
            prefs.save()
        }
        services.drag = { [weak self] paths, ids in self?.island.startDrag(paths, ids: ids) }
        services.dragAccepted = { [weak self] ok in self?.accepted = ok }
        services.dragPoint = { [weak self] in
            guard let self else { return nil }
            return NotchLayout.local(NSEvent.mouseLocation, window: window.frame, scale: island.scale)
        }

        services.enableClipboard = { [weak self] in
            guard let self else { return }
            prefs.clipboard = true
            prefs.save()
            services.sync(prefs)
            changed()
        }
        menuBar.onChange = { [weak self] in self?.changed() }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appSwitched), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(surroundingsChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(appLaunched), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lostKeys),
                                               name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(gotKeys),
                                               name: NSWindow.didBecomeKeyNotification, object: window)
        ws.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(motionChanged),
                       name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        engine.command(["cmd": "calm", "on": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])
        // Uhr gestellt oder Zeitzone gewechselt: Termine fallen anders.
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(timeChanged), name: name, object: nil)
        }
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        // Gesperrt und entsperrt meldet macOS nur auf diesem Weg.
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenLocked), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(screenUnlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(accentChanged),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
        appearance = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyAppearance() }
        }
        follow.moved = { [weak self] in self?.followLook() }
        services.follow = { [weak self] r in self?.followRequest(r) }
        applyAppearance()
        readSettings()
        menuBar.start()
        if !driven { syncFollow() }
    }

    private func setUpTerminal() {
        terminal.command = { [weak self] c in self?.send(c) }
        terminal.lang = { [weak self] in self?.engine.state()["lang"] as? String ?? "En" }
        terminal.scale = { [weak self] in self.flatMap { b in b.screen.map(b.scale) } ?? 1 }
        terminal.guardExecutable = Bundle.main.executableURL
        terminal.backing = { [weak self] in self?.screen?.backingScaleFactor ?? 2 }
        terminal.area = { [weak self] in
            guard let self, let s = screen else { return CGSize(width: 1080, height: 648) }
            return NotchLayout.terminalArea(frame: s.frame, visible: s.visibleFrame, bar: s.barHeight,
                                             notch: s.notchRange == nil ? 0 : s.safeAreaInsets.top, scale: scale(s))
        }
        terminal.focusChanged = { [weak self] in
            // Ein Vollbild, das während des Tippens kam, gilt erst jetzt.
            self?.checkFullscreen()
            self?.changed()
        }
        terminal.clicked = { [weak self] in
            self?.window.takesKeys = true
            self?.window.makeKey()
        }
        services.terminal = { [weak self] r in
            guard let self else { return }
            switch r["do"] as? String {
            case "terminal_open":
                // Aus, dann wird nirgends verbunden.
                guard engine.state()["rex"] as? Bool == true else { return }
                terminal.open(block: r["block"] as? String ?? "", server: r["server"] as? String ?? "",
                              pids: (r["pids"] as? [Int] ?? []).map { Int32(truncatingIfNeeded: $0) },
                              start: (r["start"] as? NSNumber)?.uint64Value, zoom: r["zoom"] as? Int ?? 0)
            case "terminal_close": terminal.close()
            case "terminal_lock": terminal.lock()
            case "terminal_rex":
                terminal.showInApp { [weak self] in
                    self?.close("outside")
                    if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") {
                        NSWorkspace.shared.openApplication(at: app, configuration: .init())
                    }
                }
            default: break
            }
        }
    }

    /// Vor einem Neustart: Ein offenes Terminal gibt seinen Block in Rex zurück.
    func releaseTerminal() {
        terminal.close()
    }

    /// Ein Befehl an die Brücke von außen (der Updater).
    func report(_ command: [String: Any]) {
        send(command)
    }

    private func send(_ command: [String: Any]) {
        engine.command(command)
        changed()
    }

    private var systemDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func applyAppearance() {
        let dark = systemDark
        send(["cmd": "appearance", "dark": dark])
        if dark != darkGiven {
            darkGiven = dark
            NotificationCenter.default.post(name: Self.appearanceGiven, object: self)
        }
        applyRusty()
    }

    @objc func timeChanged() {
        DispatchQueue.main.async { [weak self] in
            NSTimeZone.resetSystemTimeZone()
            self?.send(["cmd": "time_changed"])
        }
    }
    @objc func willSleep() { send(["cmd": "sleep"]) }
    @objc func screenLocked() { send(["cmd": "locked", "on": true]) }
    @objc func screenUnlocked() { send(["cmd": "locked", "on": false]) }

    /// „Bewegung reduzieren“ von macOS: die Notch ändert ihre Größe ohne Fahrt.
    @objc func motionChanged() {
        send(["cmd": "calm", "on": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])
    }

    @objc func woke() {
        send(["cmd": "resumed"])
        services.woke()
        watchFullscreen()
        syncFollow()
    }

    @objc private func accentChanged() { applyRusty() }

    /// Folgt der Stil Rusty Files, seine Werte an die Brücke geben.
    private func applyRusty() {
        let follow = settings["follow_rusty_alone"] as? Bool ?? false
        if follow { rusty.start() } else { rusty.stop() }
        let look = follow ? rusty.look(systemDark: systemDark) : nil
        Renderer.family = look?.font ?? ""
        rustyScale = look?.textScale ?? 1
        send(look?.command(systemAccent: NSColor.controlAccentColor.hex) ?? ["cmd": "rusty", "off": true])
    }

    /// Alles, was von den Einstellungen abhängt, nach jeder Änderung.
    private func readSettings() {
        let follow = settings["follow_rusty_alone"] as? Bool
        settings = engine.state()["settings"] as? [String: Any] ?? [:]
        if !driven { hotkeys.set(settings["shortcuts"] as? [String: String] ?? [:]) }
        if follow != settings["follow_rusty_alone"] as? Bool { applyRusty() }
        language.set((settings["huds"] as? [String: Any])?["language"] as? Bool ?? false)
        let a = settings["aside"] as? [String: Any] ?? [:]
        var config = AsideWatch.Config()
        config.first = a["first"] as? String ?? config.first
        config.second = a["second"] as? String ?? config.second
        config.lock = a["lock"] as? String ?? config.lock
        config.reach = a["reach"] as? String ?? config.reach
        if !MacServices.offline { aside.set(config) }
        window.sharingType = settings["hide_in_capture"] as? Bool ?? false ? .none : .readOnly
        checkFullscreen()
        services.sync(prefs)
    }

    private func checkFullscreen() {
        let hide = settings["hide_fullscreen"] as? Bool ?? true
        // Nie, während im Terminal getippt wird.
        let now = hide && !terminal.focused && !MacServices.offline && (screen.map { Fullscreen.covers($0) } ?? false)
        if now != fullscreen {
            fullscreen = now
            if now {
                window.orderOut(nil)
                terminal.windowHidden()
            }
            // Die Brücke hält Erinnerungen und Töne zurück, bis es endet.
            send(["cmd": "fullscreen", "on": now])
        }
    }

    /// Ein anderes Fenster hat die Tastatur genommen. Ein offenes Terminal
    /// bleibt trotzdem stehen: nur ein Klick daneben schließt es.
    @objc private func lostKeys() {
        guard window.takesKeys else { return }
        guard terminal.focused else { return close("outside") }
        terminal.keysElsewhere(true)
        let switches = appSwitches
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            // Ohne App-Wechsel war es ein Versehen: zurückholen.
            guard let self, terminal.focused, !window.isKeyWindow, switches == appSwitches, NSApp.keyWindow == nil else { return }
            window.makeKey()
        }
    }

    @objc private func gotKeys() { terminal.keysElsewhere(false) }

    private func close(_ how: String) {
        engine.command(["cmd": how])
        changed()
    }

    private func watchOutside(_ open: Bool) {
        if open, closers.isEmpty {
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            closers = [
                NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close("outside") },
                NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] e in
                    if let self, e.window !== window, !(e.window is NSPanel) { close("outside") }
                    return e
                },
                // Ohne Tastaturfokus sieht man Esc nur mit den Bedienungshilfen.
                NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
                    if e.keyCode == 53 { self?.close("escape") }
                },
            ].compactMap { $0 }
        } else if !open, !closers.isEmpty {
            closers.forEach(NSEvent.removeMonitor)
            closers = []
        }
    }

    /// Neue vordere App: nur ihr Menü lesen. Es steht nicht immer sofort,
    /// deshalb noch zweimal kurz danach.
    @objc private func appSwitched() {
        appSwitches += 1
        services.screenshots.folderMayHaveChanged()
        let since = Date()
        for delay in [0, 0.15, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.menuBar.poll(switched: since) }
        }
        watchFullscreen()
        changed()
        // Ein neues Fenster stellt sich erst noch auf.
        for delay in [0.05, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.followLook() }
        }
    }

    @objc private func surroundingsChanged() {
        appSwitched()
    }

    /// Ein Vollbild baut sich erst auf: gleich und kurz danach nachsehen.
    private func watchFullscreen() {
        for delay in [0.1, 0.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.checkFullscreen() }
        }
    }

    @objc private func screensChanged() {
        link?.invalidate()
        link = nil
        menuBar.fullScan()
        terminal.refit()
        syncFollow()
        changed()
    }

    // MARK: Auf den Bildschirm des Benutzers

    private var following: FollowKind? { FollowKind(rawValue: prefs.monitor) }

    /// Nach dem Start, einer anderen Wahl (`prefs`), anderen Bildschirmen und dem
    /// Aufwachen.
    func syncFollow() {
        followSynced = prefs.monitor
        guard !driven else { return }
        followTimer?.invalidate()
        followTimer = nil
        followSeen = []
        engine.command(["cmd": "follow_forget"])
        let screens = NSScreen.screens
        if let kind = following {
            var body: [String: Any] = [
                "here": followHere,
                "screens": screens.enumerated().map { ["id": $0.element.uuid, "rect": $0.element.followRect, "main": $0.offset == 0] },
            ]
            body["wanted"] = FollowWatch.screen(kind)?.followRect
            let i = Engine.followStay(body)
            followHere = screens.indices.contains(i) ? screens[i].uuid : ""
        }
        follow.set(screens.count > 1 ? following : nil)
        followLook()
    }

    /// Wo der Benutzer ist; die Brücke erfährt nur Änderungen.
    private func followLook() {
        guard let kind = follow.kind, let here = screen?.followRect, let on = FollowWatch.screen(kind)?.followRect,
              followSeen != [on, here] else { return }
        followSeen = [on, here]
        engine.command(["cmd": "follow_see", "on": on, "here": here])
        services.run()
    }

    private func followStep() {
        followTimer = nil
        followSeen = []
        followLook()
        let target = NSScreen.screens.first { $0.followRect == followSeen.first }
        let held = NSEvent.pressedMouseButtons != 0 || RunLoop.current.currentMode == .eventTracking || Snip.running()
        engine.command(["cmd": "follow_step", "held": held,
                        "covered": target.map { Fullscreen.covers($0, anyApp: true) } ?? false])
        // Ein verworfener Wunsch (Vollbild) zählt beim nächsten Mal neu.
        followSeen = []
        services.run()
        changed()
    }

    private func followRequest(_ r: [String: Any]) {
        switch r["do"] as? String {
        case "follow_wait":
            followTimer?.invalidate()
            let t = Timer(timeInterval: r["s"] as? Double ?? 0.4, repeats: false) { [weak self] _ in self?.followStep() }
            RunLoop.main.add(t, forMode: .common)
            followTimer = t
        case "follow_step": followStep()
        case "follow_look":
            followSeen = []
            followLook()
        case "follow_move":
            let rect = r["screen"] as? [Int] ?? []
            if following != nil, let s = NSScreen.screens.first(where: { $0.followRect == rect }) {
                followHere = s.uuid
                followSeen = []
                checkFullscreen()
                apply(s)
            }
            engine.command(["cmd": "follow_moved"])
            changed()
        default: break
        }
    }

    // MARK: Versteckt

    /// Ob zugeklappt gerade nichts zu sehen sein soll.
    private var closedHidden: Bool {
        settings["minimal"] as? Bool == true && settings["closed_hidden"] as? Bool == true
    }

    /// Solange nichts zu sehen ist, lauscht nur die Maus auf den oberen Rand;
    /// Klicks gehen durch. Ein Tracking-Gebiet am Streifen kann das nicht
    /// ersetzen: ein Fenster mit `ignoresMouseEvents` meldet keinen Zeiger,
    /// ohne es finge der Streifen die Klicks. Je Bewegung nur ein Vergleich
    /// (Rechnen unter 0,1 µs), solange der Zeiger fern vom Rand ist.
    private func watchEdge(_ on: Bool) {
        if on, edgeMonitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
            edgeMonitors = [
                NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in self?.edge(e) },
                NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
                    self?.edge(e)
                    return e
                },
            ].compactMap { $0 }
        } else if !on, !edgeMonitors.isEmpty {
            edgeMonitors.forEach(NSEvent.removeMonitor)
            edgeMonitors = []
            edgeInside = false
        }
    }

    /// Das Fenster nimmt nur, wo es nichts zu verdecken gibt (echte Notch),
    /// bei „Nur per Klick“ und für gezogene Dateien.
    private func edgeTakes(dragging: Bool) -> Bool {
        edgeCutout || dragging || settings["hover"] as? String == "ClickOnly"
    }

    private func edge(_ e: NSEvent) {
        let p = NSEvent.mouseLocation
        let inside = NotchLayout.inEdge(p, edgeZone)
        let dragging = e.type == .leftMouseDragged
        let through = !(inside && edgeTakes(dragging: dragging))
        if window.ignoresMouseEvents != through { window.ignoresMouseEvents = through }
        // Ein fremder Zug öffnet nicht; Dateien meldet das Fenster selbst.
        guard !dragging else { return }
        if inside {
            engine.pointer(9, p)
            engine.pointer(0, NotchLayout.local(p, window: window.frame, scale: island.scale))
        } else if edgeInside {
            engine.pointer(1)
        } else {
            return
        }
        edgeInside = inside
        changed()
    }

    private func pid(_ note: Notification) -> pid_t? {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
    }

    @objc private func appLaunched(_ note: Notification) {
        if let p = pid(note) { menuBar.appeared(p) }
    }

    @objc private func appQuit(_ note: Notification) {
        if let p = pid(note) { menuBar.disappeared(p) }
    }

    func rescan() {
        menuBar.fullScan()
        changed()
    }

    func changed() {
        guard !queued, !driven else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.tick()
        }
    }

    /// Der gewählte Monitor; fehlt er, der Hauptbildschirm. Von selbst wechselt
    /// sie nur, wenn sie dem Benutzer nachkommen soll.
    var screen: NSScreen? {
        let wanted = following == nil ? prefs.monitor : followHere
        return NSScreen.screens.first { $0.uuid == wanted } ?? NSScreen.screens.first
    }

    /// Grundgröße nach der Menüleiste, mal die eingestellte Größe.
    private func scale(_ s: NSScreen) -> CGFloat {
        let own = CGFloat(settings["scale"] as? Double ?? 1) * rustyScale
        return min(max(s.barHeight / 30, 0.7), 1.25) * min(max(own, 0.8), 1.6)
    }

    /// Die Mitte oben, an einer echten Notch deren Mitte.
    private func center(_ s: NSScreen) -> CGFloat {
        s.notchRange.map { ($0.lowerBound + $0.upperBound) / 2 } ?? s.frame.width / 2
    }

    private func maxWidth(_ s: NSScreen) -> CGFloat {
        let known = s.hasMenuBar
        return NotchLayout.maxWidth(
            center: center(s),
            menuEnd: known ? menuBar.menus.width(s.uuid) : nil,
            statusStart: known ? menuBar.statusWidth.map { s.frame.width - $0 } : nil)
    }

    private var now: Double { CACurrentMediaTime() }
    private var idle: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Ein Schritt der Brücke; geänderte Einstellungen gelten sofort.
    func step(now: Double, idle: Double, wall: Double = Date().timeIntervalSince1970) -> BrimsyFrame {
        let f = engine.frame(now: now, idle: idle, wall: wall)
        if rev != f.rev {
            rev = f.rev
            readSettings()
        }
        return f
    }

    /// Der Brücke die Maße des Bildschirms geben, auf dem die Notch ist.
    private func apply(_ s: NSScreen) {
        let k = scale(s)
        engine.setScreen(s.frame.width / k, (s.frame.height - s.barHeight) / k, s.backingScaleFactor * k)
        engine.setMaxWidth(maxWidth(s) / k)
        // Eine echte Notch: daneben statt dahinter zeichnen.
        let notch = s.notchRange.map { CGSize(width: ($0.upperBound - $0.lowerBound) / k, height: s.safeAreaInsets.top / k) } ?? .zero
        if notch != cutout {
            cutout = notch
            engine.command(["cmd": "cutout", "w": notch.width, "h": notch.height])
        }
    }

    @objc private func tick() {
        guard !driven, let s = screen else { return }
        // Auch ein fester Monitor: wer dann „nachkommen“ wählt, beginnt dort.
        followHere = s.uuid
        apply(s)
        // Vor jedem Schritt, in dem sich die Notch öffnen könnte.
        verifyPointer()
        let f = step(now: now, idle: idle)
        let before = window.frame
        show(s, f)
        dim.show(f.dim != 0 && !Measure.on && !offScreen ? s.frame : nil)
        // Die Fläche hat sich unter dem Zeiger geändert.
        if window.frame != before, verifyPointer() { changed() }
        schedule(f, s)
        watchOutside(f.open != 0 && !Measure.on)
        keys(f.wants_keys != 0 || terminal.focused)
        services.run()
        if f.open_settings != 0 { openSettings(Int(f.open_settings)) }
    }

    /// Holt ein ausgebliebenes `mouseExited` nach. Solange ein Menü oder ein
    /// Zug läuft, bleibt alles, wie es ist.
    @discardableResult
    private func verifyPointer() -> Bool {
        guard window.isVisible, !Measure.on, RunLoop.current.currentMode != .eventTracking else { return false }
        let mouse = NSEvent.mouseLocation
        engine.pointer(9, mouse)
        return engine.pointer(8, NotchLayout.local(mouse, window: window.frame, scale: island.scale))
    }

    /// Die Tastatur nur, solange ein Feld sie will; danach hat sie wieder die
    /// vordere App.
    private func keys(_ wanted: Bool) {
        guard window.takesKeys != wanted else { return }
        window.takesKeys = wanted
        if wanted {
            window.makeKey()
            // Im Terminal bleibt die Tastatur dort.
            if !terminal.focused { window.makeFirstResponder(island) }
        } else if window.isKeyWindow {
            window.orderOut(nil)
            if !offScreen { window.orderFrontRegardless() }
        }
    }

    func fileDrag(_ phase: String, _ paths: [String]) -> Bool {
        accepted = false
        services.send(["cmd": phase, "paths": paths])
        services.run()
        return accepted
    }

    func dragOutEnded(_ ids: [Int], dropped: Bool) {
        services.send(["cmd": "drag_done", "ids": ids, "dropped": dropped])
        engine.pointer(1)
        changed()
    }

    /// Ein Fenster, immer oben mittig; es wächst mit der Form nach unten.
    private func show(_ s: NSScreen, _ f: BrimsyFrame) {
        let k = scale(s)
        let surface = NotchLayout.surface(size: CGSize(width: CGFloat(f.w), height: CGFloat(f.h)),
                                          body: CGSize(width: CGFloat(f.body_w), height: CGFloat(f.body_h)), scale: k)
        // Versteckt und zugeklappt: nichts zu sehen, nur der Rand hört zu.
        let gone = closedHidden && f.body_h < 0.5 && f.away == 0 && f.open == 0
        let notchHeight = s.notchRange == nil ? 0 : s.safeAreaInsets.top
        edgeZone = NotchLayout.edgeZone(screen: s.frame, center: center(s), width: CGFloat(f.body_w) * k,
                                        cutout: notchHeight, scale: k)
        edgeCutout = notchHeight > 0
        let w = surface.window.width, body = surface.body
        let h = gone ? edgeZone.height : max(surface.window.height, 1)
        island.scale = k
        let frame = NSRect(x: (s.frame.minX + center(s) - w / 2).rounded(), y: s.frame.maxY - h, width: w, height: h)
        window.setFrame(frame, display: false)
        backdrop.show(kind: f.away != 0 || f.body_h < 0.5 ? 0 : f.glass, body: body, frame: f, scale: k, dark: f.light == 0)
        island.needsDisplay = true
        if f.term != 0 {
            // Fläche zählt von oben, das Fenster von unten.
            terminal.place(NSRect(x: (CGFloat(f.term_x) * k).rounded(), y: (h - CGFloat(f.term_y + f.term_h) * k).rounded(),
                                  width: (CGFloat(f.term_w) * k).rounded(), height: (CGFloat(f.term_h) * k).rounded()))
        }
        equalizer.show(f.eq != 0 ? CGPoint(x: CGFloat(f.eq_x), y: CGFloat(f.eq_y)) : nil, scale: k, height: h)
        aside.away = f.away != 0
        if f.away == 0 {
            var place = body.offsetBy(dx: frame.minX, dy: frame.minY)
            // Versteckt: ein schmaler Streifen am Rand merkt die Maus noch (`HIDDEN_HIT`).
            if place.height < 3 { place = CGRect(x: place.minX, y: place.maxY - 3, width: place.width, height: 3) }
            aside.place = place
        }
        // Ausgewichen nimmt der Strich keine Klicks.
        window.ignoresMouseEvents = f.away != 0 || Measure.on
            || gone && !(NotchLayout.inEdge(NSEvent.mouseLocation, edgeZone) && edgeTakes(dragging: NSEvent.pressedMouseButtons != 0))
        watchEdge(gone && !Measure.on)
        if Measure.on { window.alphaValue = 0.01 }
        if f.away != 0 { aside.look() }
        if !fullscreen && !offScreen { window.orderFrontRegardless() }
    }

    private func schedule(_ f: BrimsyFrame, _ s: NSScreen) {
        timer?.invalidate()
        timer = nil
        if f.fps > 0 {
            // Ein DisplayLink gehört zu seinem Monitor.
            if link == nil || linkFPS != f.fps || linkScreen != s.uuid {
                linkScreen = s.uuid
                link?.invalidate()
                let l = s.displayLink(target: self, selector: #selector(tick))
                l.preferredFrameRateRange = CAFrameRateRange(minimum: min(f.fps, 30), maximum: f.fps, preferred: f.fps)
                l.add(to: .main, forMode: .common)
                link = l
                linkFPS = f.fps
            }
        } else {
            link?.invalidate()
            link = nil
            if f.next_wake > 0 {
                let t = Timer(timeInterval: max(f.next_wake - now, 0.02), target: self, selector: #selector(tick), userInfo: nil, repeats: false)
                t.tolerance = 0.05
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
        }
        // Solange die Figur ruht: auf die erste Mausbewegung achten.
        if f.resting != 0, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
                self?.wakeFromRest()
            }
        } else if f.resting == 0, let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    private func wakeFromRest() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        engine.inputActivity()
        changed()
    }

    /// Beim Start: was der Mac über die Anmeldung weiß.
    func reportLogin() {
        send(["cmd": "login_state", "on": LoginItem.enabled])
    }

    func contextMenu() -> NSMenu { (NSApp.delegate as? AppDelegate)?.menu() ?? NSMenu() }

    /// Nur zum Prüfen: das Fenster, wie es gerade steht.
    var windowReport: String {
        "notch visible=\(window.isVisible) frame=\(window.frame) number=\(window.windowNumber)\n" +
        "screen=\(String(describing: screen?.frame)) max=\(String(describing: screen.map(maxWidth)))" +
        "\nterminal=\(String(describing: terminal.pane?.frame)) live=\(terminal.pane?.input.enabled == true)"
    }
}
