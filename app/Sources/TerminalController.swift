import AppKit

/// Das offene Terminal: verbindet, zeigt, sperrt. Ohne offenes Terminal gibt es
/// weder Ansicht noch Verbindung.
final class TerminalController {
    private(set) var pane: TerminalPane?
    private(set) var link: RexLink?
    private var exit: DispatchSourceProcess?
    private var target: (block: String, server: String, pids: [Int32], start: UInt64?)?
    private var retried = false
    /// Sitzung vorbei: kein neues Verbinden, keine Eingabe mehr.
    private var over = false

    private let container: NSView
    /// Befehle an die Brücke.
    var command: ([String: Any]) -> Void = { _ in }
    var focusChanged: () -> Void = {}
    /// Ein Klick ins Terminal: erst dann will es die Tastatur.
    var clicked: () -> Void = {}
    /// Der Platz für das Terminal in der Notch in Punkten, Punkte je Einheit
    /// der Brücke und Pixel je Punkt des Monitors.
    var area: () -> CGSize = { CGSize(width: 1080, height: 648) }
    var backing: () -> CGFloat = { 2 }
    /// Setzt bei einem Absturz die alte Größe zurück.
    var guardExecutable: URL?
    var scale: () -> CGFloat = { 1 }
    var lang: () -> String = { "De" }
    private func t(_ de: String, _ en: String) -> String { L10n.text(lang(), de, en) }
    /// Beginn des laufenden Prozesses in Mikrosekunden; `nil`: keiner. In
    /// Prüfungen ersetzbar.
    var started: (Int32) -> UInt64? = TerminalController.startTime

    static func startTime(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        // `SZOMB`: beendet, nur noch nicht abgeholt.
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != 5 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    /// Noch dasselbe Programm: eine wiederverwendete PID zählt nicht.
    private var sameProgram: Bool {
        guard let target, let agent = target.pids.first else { return true }
        guard let start = target.start else { return false }
        return started(agent) == start
    }

    private(set) var focused = false
    /// Unterschied zur Schriftgröße aus Rex in Punkten.
    private(set) var zoom = 0
    /// Die Größe aus Rex.
    private var base = TerminalPane.fallbackSize
    private var resize: DispatchWorkItem?
    /// So lange Ruhe, bis Rex die neue Größe bekommt.
    static let settle = 0.3

    init(container: NSView) {
        self.container = container
    }

    func open(block: String, server: String, pids: [Int32], start: UInt64? = nil, zoom: Int = 0) {
        close()
        self.zoom = zoom
        base = TerminalPane.fallbackSize
        target = (block, server, pids, start ?? pids.first.flatMap(started))
        retried = false
        over = false
        let pane = TerminalPane()
        pane.isHidden = true
        pane.input.send = { [weak self] type, payload in
            guard let self else { return }
            guard sameProgram else { return lock() }
            link?.send(type, payload)
        }
        pane.input.focusChanged = { [weak self] on in
            guard let self, focused != on else { return }
            focused = on
            pane.term.hasFocus = on
            command(["cmd": "terminal_focus", "on": on])
            focusChanged()
        }
        pane.input.zoom = { [weak self] step in self?.change(step) }
        pane.input.clicked = { [weak self] in
            self?.link?.reclaim()
            self?.clicked()
        }
        pane.appearanceSwitched = { [weak self] dark in self?.link?.recolor(dark: dark) }
        pane.reconnect = { [weak self, weak pane] in
            if pane?.message == nil, pane?.foreign != nil { self?.link?.reclaim() } else { self?.connect() }
        }
        container.addSubview(pane)
        self.pane = pane
        pane.setFont(RexKeys.size(base: base, delta: zoom))
        // Die Notch hat gleich ihre feste Größe; das Raster richtet sich danach.
        announce()
        // Endet das Programm der Sitzung, ist sofort Schluss mit der Eingabe.
        if let agent = pids.first {
            let source = DispatchSource.makeProcessSource(identifier: agent, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in self?.lock() }
            source.resume()
            exit = source
        }
        connect()
    }

    private func connect() {
        guard let target, let pane, !over else { return }
        // Das Programm der Sitzung muss noch laufen; seine Shell reicht nicht.
        if !sameProgram {
            pane.isHidden = false
            return ended()
        }
        link?.close()
        pane.input.enabled = false
        pane.message = t("Verbinde mit Rex …", "Connecting to Rex…")
        pane.foreign = nil
        let link = RexLink(server: target.server, block: target.block, pids: target.pids)
        link.guardExecutable = guardExecutable
        link.plan = { [weak self, weak pane] cell in
            guard let self, let pane else { return (80, 24) }
            base = TerminalPane.pointSize(cell: cell, backing: backing())
            pane.setFont(RexKeys.size(base: base, delta: zoom))
            return pane.grid
        }
        link.onUpdates = { [weak self] updates in updates.forEach { self?.apply($0) } }
        self.link = link
        link.start()
    }

    /// Die Notch bleibt, wie sie ist: erst die Schrift, nach kurzer Ruhe
    /// einmal Spalten und Zeilen für Rex.
    private func change(_ step: RexKeys.Zoom) {
        guard let pane else { return }
        let next = RexKeys.zoomed(zoom, step, base: base)
        guard next != zoom else { return }
        zoom = next
        command(["cmd": "terminal_zoom", "zoom": next])
        pane.resizeFont(RexKeys.size(base: base, delta: next))
        resize?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let pane = self.pane else { return }
            link?.want(cols: pane.grid.cols, rows: pane.grid.rows)
        }
        resize = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
    }

    /// Die Tastatur ging an eine andere App, das Terminal bleibt offen.
    func keysElsewhere(_ away: Bool) {
        pane?.elsewhere = away && focused ? t("Tastatur ist in einer anderen App – ins Terminal klicken", "Keyboard is in another app – click the terminal") : nil
    }

    /// Anderer Monitor, andere Auflösung: einmal neu.
    func refit() {
        guard let pane else { return }
        announce()
        link?.want(cols: pane.grid.cols, rows: pane.grid.rows)
    }

    /// Sagt der Brücke, wie groß die Notch wird.
    private func announce() {
        guard let pane else { return }
        pane.area = area()
        let k = scale()
        // Ränder und Kopfzeile wie in `bridge/src/engine/terminal.rs`.
        command(["cmd": "terminal_size", "w": pane.area.width / k + 20, "h": pane.area.height / k + 52])
    }

    /// Die Brücke meldet: Sitzung beendet oder Block neu belegt.
    func lock() {
        link?.lock(.ended)
        ended()
    }

    private func ended() {
        over = true
        pane?.input.enabled = false
        pane?.message = t("Sitzung beendet – Eingabe gesperrt", "Session ended – input locked")
    }

    private func apply(_ update: RexUpdate) {
        guard let pane else { return }
        switch update {
        case .screen(let cols, let rows, let content):
            pane.fit(cols: cols, rows: rows)
            pane.show(content)
            pane.isHidden = false
        case .output(let bytes):
            pane.output(bytes)
        case .theme(let theme):
            pane.theme = theme
        case .foreign(let other):
            pane.foreign = other ? t("In Rex aktiv – klicken zum Übernehmen", "Active in Rex – click to take over") : nil
        case .live:
            if link?.lockReason == nil {
                pane.input.enabled = true
                pane.message = nil
            }
        case .locked(let why):
            pane.input.enabled = false
            pane.isHidden = false
            switch why {
            case .ended: ended()
            case .lost:
                pane.message = t("Verbindung zu Rex verloren – klicken zum Verbinden", "Lost the connection to Rex – click to reconnect")
                if !retried {
                    retried = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak pane] in
                        if pane != nil, self?.pane === pane { self?.connect() }
                    }
                }
            case .noServer:
                pane.message = t("Rex läuft nicht – klicken zum Verbinden", "Rex is not running – click to connect")
            case .elsewhere:
                // Mit der Tastatur darin nie schließen: Tasten fielen sonst nach vorn.
                if focused { ended() } else { command(["cmd": "terminal_unavailable"]) }
            }
        }
    }

    /// Der Platz in der Notch, in Koordinaten des Fensters (unten links).
    func place(_ visible: NSRect) {
        guard let pane else { return }
        // Oben bündig und mittig; nur der Ausschnitt wächst.
        pane.seat(visible)
    }

    /// Geht auch nach Sitzungsende und ohne Verbindung.
    func showInApp(_ done: @escaping () -> Void) {
        guard let target else { return done() }
        let click = AgentWindow.clicks.next()
        RexLink.showInApp(server: target.server, block: target.block, click: click) {
            if AgentWindow.clicks.isNewest(click) { done() }
        }
    }

    /// Die Notch wird ausgeblendet (Vollbild): ohne Tastatur darin geht der
    /// Block zurück, statt unsichtbar klein zu bleiben.
    func windowHidden() {
        guard pane != nil, !focused else { return }
        command(["cmd": "outside"])
        close()
    }

    func close() {
        resize?.cancel()
        resize = nil
        exit?.cancel()
        exit = nil
        link?.close()
        link = nil
        target = nil
        if let pane {
            if focused {
                focused = false
                focusChanged()
            }
            pane.input.enabled = false
            pane.removeFromSuperview()
            self.pane = nil
        }
    }
}
