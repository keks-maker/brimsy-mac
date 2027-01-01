import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Ob auf `screen` gerade eine App im Vollbild läuft. Nur Lage und Besitzer der
/// Fenster, keine Namen und keine Bildschirmaufnahme.
enum Fullscreen {
    /// Mit `anyApp` zählt jedes Programm: wer mit der Maus hinübergeht, hat
    /// das dort im Vollbild Laufende nicht vorn.
    static func covers(_ screen: NSScreen, anyApp: Bool = false) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let primary = NSScreen.screens.first, anyApp || front != nil,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Die Fensterliste zählt von oben links.
        let area = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY,
                          width: screen.frame.width, height: screen.frame.height)
        var menuBar = false, filled = false, below = false
        for w in list {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            if layer == Int(CGWindowLevelForKey(.mainMenuWindow)), w[kCGWindowOwnerName as String] as? String == "Window Server",
               area.intersects(r) { menuBar = true }
            guard layer == 0, anyApp || w[kCGWindowOwnerPID as String] as? pid_t == front, r.width >= area.width, r.maxY >= area.maxY else { continue }
            if r.minY <= area.minY { filled = true } else if r.minY <= area.minY + screen.safeAreaInsets.top { below = true }
        }
        return filled || (below && !menuBar)
    }
}

/// Die Tastatursprache; macOS meldet jeden Wechsel.
final class KeyboardLanguage: NSObject {
    var onChange: (_ short: String, _ layout: String) -> Void = { _, _ in }
    private var watching = false

    static func current() -> (short: String, layout: String)? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        let value = { (key: CFString) -> Any? in
            TISGetInputSourceProperty(source, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
        }
        guard let name = value(kTISPropertyLocalizedName) as? String else { return nil }
        let code = (value(kTISPropertyInputSourceLanguages) as? [String])?.first ?? name
        return (String(code.prefix(2)).uppercased(), name)
    }

    func set(_ on: Bool) {
        guard on != watching else { return }
        watching = on
        let center = DistributedNotificationCenter.default()
        let name = NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        if on {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil,
                               suspensionBehavior: .deliverImmediately)
        } else {
            center.removeObserver(self, name: name, object: nil)
        }
    }

    @objc private func changed() {
        if let c = Self.current() { onChange(c.short, c.layout) }
    }
}

/// Start bei der Anmeldung. Ohne Ja wird nie etwas eingetragen.
enum LoginItem {
    static var enabled: Bool { !MacServices.offline && SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        if MacServices.offline { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Anmeldeobjekt: %@", error.localizedDescription)
        }
        // Verlangt macOS eine Bestätigung, gleich dorthin.
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// Ausweichen: Zeiger und Tasten werden nur beobachtet, wenn eine Taste dafür
/// eingestellt ist, und nur nahe der Notch wird nachgesehen.
final class AsideWatch {
    struct Config: Equatable {
        var first = "Shift", second = "Forward", lock = "Back"
        var reach = "Normal"

        var keys: [String] { [first, second] }
        var usesKeys: Bool { keys.contains { ["Shift", "Ctrl", "Alt"].contains($0) } }
        var usesButtons: Bool { (keys + [lock]).contains { ["Back", "Forward"].contains($0) } }
        var reachPoints: CGFloat { ["Touch": 0, "Close": 30, "Far": 160][reach] ?? 80 }
    }

    /// `key`, `button`, `near`, `over`, `close`
    var onInput: ([String: Any]) -> Void = { _ in }
    var onLock: ([String: Any]) -> Void = { _ in }
    /// Die Notch in Bildschirmkoordinaten, dort, wo sie steht, wenn sie da ist.
    var place = CGRect.zero
    var away = false

    private var config = Config()
    private var monitors: [Any] = []
    private var timer: Timer?
    private var held: Set<Int> = []
    private var last: [Bool] = []

    static func around(_ p: CGPoint, place: CGRect, reach: CGFloat, away: Bool) -> (near: Bool, over: Bool, close: Bool) {
        let dx = max(place.minX - p.x, p.x - place.maxX, 0), dy = max(place.minY - p.y, p.y - place.maxY, 0)
        let near = place.insetBy(dx: -80, dy: -40).contains(p)
        return (near, away && place.contains(p), hypot(dx, dy) <= reach + (away ? 14 : 0))
    }

    func set(_ new: Config) {
        guard new != config || monitors.isEmpty else { return }
        config = new
        stop()
        var mask: NSEvent.EventTypeMask = []
        if config.usesKeys { mask.formUnion(.mouseMoved) }
        if config.usesButtons { mask.formUnion([.otherMouseDown, .otherMouseUp]) }
        guard !mask.isEmpty else { return }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in self?.event(e) },
            NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
                self?.event(e)
                return e
            },
        ].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        timer?.invalidate()
        timer = nil
        held = []
    }

    private func button(_ name: String) -> Int? { ["Back": 3, "Forward": 4][name] }

    private func event(_ e: NSEvent) {
        if e.type == .otherMouseDown {
            held.insert(e.buttonNumber)
            if button(config.lock) == e.buttonNumber { onLock(report()) }
        } else if e.type == .otherMouseUp {
            held.remove(e.buttonNumber)
        }
        look()
    }

    private func report() -> [String: Any] {
        let flags = NSEvent.modifierFlags
        let names: [String: NSEvent.ModifierFlags] = ["Shift": .shift, "Ctrl": .control, "Alt": .option]
        let key = config.keys.contains { names[$0].map(flags.contains) ?? false }
        let pressed = config.keys.contains { button($0).map(held.contains) ?? false }
        let at = Self.around(NSEvent.mouseLocation, place: place, reach: config.reachPoints, away: away)
        return ["key": key, "button": pressed, "near": at.near, "over": at.over, "close": at.close]
    }

    /// Nahe der Notch oder ausgewichen: zehnmal je Sekunde nachsehen, denn
    /// eine gedrückte Taste allein meldet sich ohne Bedienungshilfen nicht.
    func look() {
        let r = report()
        let flags = ["key", "button", "near", "over", "close"].map { r[$0] as? Bool ?? false }
        if flags != last {
            last = flags
            onInput(r)
        }
        let watch = away || (config.usesKeys && flags[2])
        if watch, timer == nil {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.look() }
            t.tolerance = 0.03
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !watch {
            timer?.invalidate()
            timer = nil
        }
    }
}
