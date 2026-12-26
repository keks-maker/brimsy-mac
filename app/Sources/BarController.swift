import AppKit

/// Verbindet Brücke und Fenster: Zeit, Lage, Zeichnen. Ohne Bewegung läuft
/// nichts, nur ein einzelner Zeitgeber auf den nächsten Zeitpunkt.
final class BarController: NSObject, IslandHost {
    let engine: Engine
    var prefs = MacPrefs.load()
    var openSettings: (Bool) -> Void = { _ in }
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

    init(engine: Engine) {
        self.engine = engine
        services = MacServices(engine: engine)
        super.init()
        window.contentView = island
        engine.onWake = { [weak self] in self?.changed() }
        services.changed = { [weak self] in self?.changed() }
        services.drag = { [weak self] paths, ids in self?.island.startDrag(paths, ids: ids) }
        services.dragAccepted = { [weak self] ok in self?.accepted = ok }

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
        menuBar.start()
    }

    /// Ein anderes Fenster hat die Tastatur genommen.
    @objc private func lostKeys() {
        if window.takesKeys { close("outside") }
    }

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
        let since = Date()
        for delay in [0, 0.15, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.menuBar.poll(switched: since) }
        }
        changed()
    }

    @objc private func surroundingsChanged() {
        appSwitched()
    }

    @objc private func screensChanged() {
        link?.invalidate()
        link = nil
        menuBar.fullScan()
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
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.tick()
        }
    }

    /// Der gewählte Monitor; fehlt er, der Hauptbildschirm. Nie von selbst ein
    /// anderer.
    var screen: NSScreen? {
        NSScreen.screens.first { $0.uuid == prefs.monitor } ?? NSScreen.screens.first
    }

    private func scale(_ s: NSScreen) -> CGFloat { min(max(s.barHeight / 30, 0.7), 1.25) }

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

    @objc private func tick() {
        guard let s = screen else { return }
        let k = scale(s)
        engine.setScreen(s.frame.width / k, (s.frame.height - s.barHeight) / k, s.backingScaleFactor * k)
        engine.setMaxWidth(maxWidth(s) / k)
        let f = engine.frame(now: now, idle: idle)
        show(s, f)
        schedule(f, s)
        watchOutside(f.open != 0)
        keys(f.wants_keys != 0)
        services.run()
        if f.open_settings != 0 { openSettings(f.open_settings == 2) }
    }

    /// Die Tastatur nur, solange ein Feld sie will; danach hat sie wieder die
    /// vordere App.
    private func keys(_ wanted: Bool) {
        guard window.takesKeys != wanted else { return }
        window.takesKeys = wanted
        if wanted {
            window.makeKey()
            window.makeFirstResponder(island)
        } else if window.isKeyWindow {
            window.orderOut(nil)
            window.orderFrontRegardless()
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
        let w = CGFloat(f.w) * k, h = CGFloat(f.h) * k
        island.scale = k
        window.setFrame(NSRect(x: (s.frame.minX + center(s) - w / 2).rounded(), y: s.frame.maxY - h, width: w, height: h),
                        display: false)
        island.needsDisplay = true
        window.orderFrontRegardless()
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

    func contextMenu() -> NSMenu { (NSApp.delegate as? AppDelegate)?.menu() ?? NSMenu() }

    /// Nur zum Prüfen: das Fenster, wie es gerade steht.
    var windowReport: String {
        "notch visible=\(window.isVisible) frame=\(window.frame) number=\(window.windowNumber)\n" +
        "screen=\(String(describing: screen?.frame)) max=\(String(describing: screen.map(maxWidth)))"
    }
}
