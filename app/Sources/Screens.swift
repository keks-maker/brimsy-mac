import AppKit

extension NSScreen {
    var uuid: String {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let id = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue()
        else { return localizedName }
        return CFUUIDCreateString(nil, id) as String
    }

    /// Höhe der Menüleiste (30, wenn gerade keine zu sehen ist).
    var barHeight: CGFloat {
        let h = frame.maxY - visibleFrame.maxY
        return h >= 20 ? h : max(safeAreaInsets.top, 30)
    }

    /// Ob dieser Monitor eine eigene Menüleiste hat.
    var hasMenuBar: Bool { NSScreen.screensHaveSeparateSpaces || self == NSScreen.screens.first }

    var notchRange: ClosedRange<CGFloat>? {
        guard safeAreaInsets.top > 0, let l = auxiliaryTopLeftArea, let r = auxiliaryTopRightArea else { return nil }
        return l.width...(frame.width - r.width)
    }
}

/// Die belegten Bereiche der Menüleiste über die Bedienungshilfen. Ohne die
/// Erlaubnis ist nichts bekannt; gefragt wird nur aus den Einstellungen.
///
/// macOS meldet für Statussymbole keine AX-Ereignisse (gemessen: weder Moved
/// noch Resized, Created oder Destroyed). Deshalb werden nur die Apps mit
/// Symbolen sparsam nachgeprüft; alle Apps liest der volle Durchgang.
final class MenuBarWatch {
    static var trusted: Bool { AXIsProcessTrusted() }

    static func askForTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static let pollEvery: TimeInterval = 5
    static let fullScanEvery: TimeInterval = 60

    var onChange: () -> Void = {}
    /// Breite der Statussymbole ab dem rechten Rand (auf allen Monitoren gleich).
    private(set) var statusWidth: CGFloat?
    private(set) var menus = MenuMemory()

    private var extras: [pid_t: AXUIElement] = [:]
    private var timer: Timer?
    private var lastFull = Date.distantPast
    private var scanning = false
    private var polling = false
    private var asleep = false
    private let fast = DispatchQueue(label: "de.keks.brimsy.menubar", qos: .userInitiated)
    private let slow = DispatchQueue(label: "de.keks.brimsy.menubar.scan", qos: .utility)
    private let trace = ProcessInfo.processInfo.environment["BRIMSY_TRACE"] != nil

    private struct Screen {
        var uuid: String
        /// In den Koordinaten der Bedienungshilfen (y nach unten).
        var rect: CGRect
    }

    private static func screens() -> [Screen] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map {
            Screen(uuid: $0.uuid, rect: CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height))
        }
    }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = true
            self?.schedule()
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = false
            self?.fullScan()
        }
        // Die Erlaubnis wurde erteilt oder entzogen.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"),
                                                            object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.fullScan() }
        }
        fullScan()
    }

    private func schedule() {
        let run = Self.trusted && !asleep
        if run, timer == nil {
            let t = Timer(timeInterval: Self.pollEvery, repeats: true) { [weak self] _ in
                guard let self else { return }
                if Date().timeIntervalSince(self.lastFull) > Self.fullScanEvery { self.fullScan() }
                self.poll()
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !run {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Welche Apps Statussymbole haben: alle fragen, abseits von allem.
    func fullScan() {
        schedule()
        guard Self.trusted else {
            if statusWidth != nil {
                statusWidth = nil
                menus = MenuMemory()
                extras = [:]
                onChange()
            }
            return
        }
        guard !scanning else { return }
        scanning = true
        lastFull = Date()
        let running = NSWorkspace.shared.runningApplications.map(\.processIdentifier)
        slow.async { [weak self] in
            var found: [pid_t: AXUIElement] = [:]
            for pid in running {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.1)
                if Self.attr(app, "AXExtrasMenuBar") != nil { found[pid] = app }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                self.extras = found
                if self.trace { print("menubar: full scan \(Int(-self.lastFull.timeIntervalSinceNow * 1000)) ms, \(found.count) apps with items") }
                self.poll()
                // Zum Messen: der Weg eines App-Wechsels, ohne den Fokus zu nehmen.
                if self.trace { self.poll(switched: Date()) }
            }
        }
    }

    /// Eine neue App: nur sie fragen.
    func appeared(_ pid: pid_t) {
        guard Self.trusted else { return }
        // Symbole entstehen erst kurz nach dem Start.
        for delay in [0.5, 2.0] {
            slow.asyncAfter(deadline: .now() + delay) { [weak self] in
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.1)
                guard Self.attr(app, "AXExtrasMenuBar") != nil else { return }
                DispatchQueue.main.async {
                    self?.extras[pid] = app
                    self?.poll()
                }
            }
        }
    }

    func disappeared(_ pid: pid_t) {
        extras[pid] = nil
        menus.forget(pid)
        poll()
        onChange()
    }

    /// Das Menü der vorderen App und die Lage der bekannten Symbole.
    func poll(switched: Date? = nil) {
        guard Self.trusted else { return }
        // Ein Wechsel wartet nicht auf die laufende Nachprüfung.
        if polling, switched == nil { return }
        polling = true
        let own = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication.map(\.processIdentifier).flatMap { $0 == own ? nil : $0 }
        // Beim Wechsel zählt nur das Menü.
        let apps = switched == nil ? Array(extras.values) : []
        let screens = Self.screens()
        fast.async { [weak self] in
            let menu = front.flatMap { Self.menu($0, screens) }
            var width: CGFloat?
            for app in apps {
                for r in Self.children(app, "AXExtrasMenuBar") where r.width > 0 {
                    guard let s = Self.screen(r, screens) else { continue }
                    width = max(width ?? 0, s.rect.maxX - r.minX)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.polling = false
                let before = (self.statusWidth, self.menus)
                if let front, let menu { self.menus.record(menu.screen, pid: front, width: menu.width) }
                if let width { self.statusWidth = width }
                let changed = before != (self.statusWidth, self.menus)
                if self.trace, changed || switched != nil {
                    let ms = switched.map { " \(Int(-$0.timeIntervalSinceNow * 1000)) ms after app switch" } ?? ""
                    print("menubar: status \(self.statusWidth ?? -1) menu \(menu?.width ?? -1)\(ms)")
                    fflush(stdout)
                }
                if changed { self.onChange() }
            }
        }
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ app: AXUIElement, _ bar: String) -> [CGRect] {
        guard let bar = attr(app, bar), let kids = attr(bar as! AXUIElement, "AXChildren") as? [AXUIElement] else { return [] }
        return kids.compactMap { k in
            var p = CGPoint.zero, s = CGSize.zero
            guard let pv = attr(k, "AXPosition"), let sv = attr(k, "AXSize") else { return nil }
            AXValueGetValue(pv as! AXValue, .cgPoint, &p)
            AXValueGetValue(sv as! AXValue, .cgSize, &s)
            return CGRect(origin: p, size: s)
        }
    }

    private static func screen(_ r: CGRect, _ screens: [Screen]) -> Screen? {
        screens.first { $0.rect.contains(CGPoint(x: r.midX, y: r.midY)) && r.minY - $0.rect.minY < 10 }
    }

    /// Ende des App-Menüs und auf welchem Monitor es gerade steht.
    private static func menu(_ pid: pid_t, _ screens: [Screen]) -> (screen: String, width: CGFloat)? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var out: (String, CGFloat)?
        for r in children(app, "AXMenuBar") where r.width > 0 {
            guard let s = screen(r, screens) else { continue }
            let w = r.maxX - s.rect.minX
            if w > out?.1 ?? 0 { out = (s.uuid, w) }
        }
        return out
    }
}
