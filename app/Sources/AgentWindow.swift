import AppKit
import ApplicationServices

/// Zum Fenster einer Session eines KI-Helfers, von Meldung, Karte oder Figur
/// (Vorlage: `show_session`). Von seinem Prozess über die Eltern zur App; wo die
/// Brücke ein Gespräch der App nennt, geht dieses auf. Verlangt
/// keine Berechtigung; sind die Bedienungshilfen schon erlaubt, wird das Fenster
/// mit dem Ordner im Titel gehoben.
enum AgentWindow {
    static let rex = "com.superlogical.rex"
    static let iterm = "com.googlecode.iterm2"

    struct Link {
        let pid: Int32
        let start: UInt64
    }

    enum Target: Equatable {
        /// Die App mit diesem Prozess.
        case app(Int32)
        /// Der Block in Rex: er läuft unter dem Rex-Server, nicht unter der App.
        case rex
        /// iTerm2, dessen Server sich von der App gelöst hat.
        case iterm
        case none
    }

    /// `app`: die Kennung der App mit Fenstern zu diesem Prozess, sonst `nil`.
    static func target(chain: [Link], pane: Bool, started: (Int32) -> UInt64?, name: (Int32) -> String,
                       app: (Int32) -> String?) -> Target {
        // Nur noch dieselben Prozesse: eine PID wird wiederverwendet.
        let live = chain.filter { started($0.pid) == $0.start }.map(\.pid)
        let names = live.map(name)
        for pid in live {
            if let bundle = app(pid) { return pane && bundle == rex ? .rex : .app(pid) }
        }
        if names.contains(where: { $0.hasPrefix("iTermServer") }) { return .iterm }
        // In tmux oder screen sind die Variablen von Rex nur geerbt.
        let multiplexed = names.contains { $0.hasPrefix("tmux") || $0.lowercased() == "screen" }
        return pane && !multiplexed ? .rex : .none
    }

    /// Nur der neueste Klick darf noch etwas nach vorn holen.
    final class Clicks: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func next() -> Int { lock.withLock { count += 1; return count } }
        func isNewest(_ click: Int) -> Bool { lock.withLock { click == count } }
    }

    static let clicks = Clicks()
    /// So lange darf die Suche nach dem Fenster den Wechsel zur App aufhalten.
    private static let searchLimit = 1.5

    /// Was ein Auftrag der Brücke über eine Session weiß.
    struct Way {
        var chain: [Link] = []
        var server = ""
        var block = ""
        var pane = false
        var link: URL?
        /// Nur in dieser App geht das Gespräch auf (Codex: auch ein Terminal
        /// nennt eines, dort geht es zum Fenster).
        var linkApp: String?

        init(_ request: [String: Any]) {
            chain = (request["chain"] as? [[String: Any]] ?? []).compactMap { p -> Link? in
                guard let pid = (p["pid"] as? NSNumber)?.int32Value,
                      let start = (p["start"] as? NSNumber)?.uint64Value else { return nil }
                return Link(pid: pid, start: start)
            }
            if let rex = request["rex"] as? [String: Any], let s = rex["server"] as? String, let b = rex["block"] as? String {
                (server, block, pane) = (s, b, true)
            }
            link = (request["link"] as? String).flatMap(URL.init)
            linkApp = request["link_app"] as? String
        }

        /// Ob das Gespräch dieser Session aufgeht, wenn sie in `app` läuft.
        func opensTalk(app: String?, handled: (URL) -> Bool) -> Bool {
            guard let link, linkApp == nil || linkApp == app else { return false }
            return handled(link)
        }
    }

    static func target(of way: Way) -> Target {
        target(chain: way.chain, pane: way.pane, started: TerminalController.startTime, name: processName,
               app: { windowApp($0)?.bundleIdentifier })
    }

    private static func handled(_ url: URL) -> Bool { NSWorkspace.shared.urlForApplication(toOpen: url) != nil }

    private static func bundle(_ target: Target) -> String? {
        if case .app(let pid) = target { return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
        return nil
    }

    /// Ob es zu dieser Session einen Weg gibt: nur dann zeigt die Notch den Knopf.
    static func leadsSomewhere(_ request: [String: Any]) -> Bool {
        let way = Way(request)
        let found = target(of: way)
        return found != .none || way.opensTalk(app: bundle(found), handled: handled)
    }

    static func open(_ request: [String: Any], _ done: @escaping (Bool) -> Void) {
        let way = Way(request)
        let folder = request["folder"] as? String ?? ""
        let click = clicks.next()
        let found = target(of: way)
        let talk = way.opensTalk(app: bundle(found), handled: handled) ? way.link : nil
        // Erst das Fenster, dann darin das Gespräch.
        let shown = {
            if let talk { NSWorkspace.shared.open(talk) }
            done(true)
        }
        switch found {
        case .app(let pid):
            guard let app = NSRunningApplication(processIdentifier: pid) else { return done(false) }
            bring(app, folder: folder, click: click, shown)
        case .iterm:
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: iterm).first
            else { return done(false) }
            bring(app, folder: folder, click: click, shown)
        case .rex:
            guard way.pane, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rex) else { return done(false) }
            // Erst Sitzung und Block wählen, dann die App.
            RexLink.showInApp(server: way.server, block: way.block, click: click) {
                guard clicks.isNewest(click) else { return }
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
                done(true)
            }
        case .none:
            talk == nil ? done(false) : shown()
        }
    }

    static func processName(_ pid: Int32) -> String {
        var name = [CChar](repeating: 0, count: 64)
        let n = proc_name(pid, &name, UInt32(name.count))
        return n > 0 ? String(decoding: name.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
    }

    /// Die App zu `pid`, wenn man zu ihr wechseln kann: keine Hilfsprogramme in
    /// einem Paket (Electron), ohne Dock-Symbol nur mit einem Fenster.
    static func windowApp(_ pid: Int32) -> NSRunningApplication? {
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL,
              url.pathExtension == "app", !url.deletingLastPathComponent().path.contains(".app/") else { return nil }
        switch app.activationPolicy {
        case .regular: return app
        case .accessory: return hasWindow(pid) ? app : nil
        default: return nil
        }
    }

    private static func hasWindow(_ pid: Int32) -> Bool {
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.contains {
            ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }
    }

    private static func bring(_ app: NSRunningApplication, folder: String, click: Int,
                              _ done: @escaping () -> Void) {
        app.unhide()
        guard AXIsProcessTrusted(), !folder.isEmpty else {
            activate(app)
            return done()
        }
        let pid = app.processIdentifier
        inTime(click: click, limit: searchLimit, work: { raise(pid, folder: folder, wanted: $0) }) {
            activate(app)
            done()
        }
    }

    /// Wie ein Klick ins Dock: wechselt den Space und holt Abgelegtes zurück.
    private static func activate(_ app: NSRunningApplication) {
        let twins = app.bundleIdentifier.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).count } ?? 0
        if let url = app.bundleURL, twins < 2 {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
    }

    /// `work` abseits des Hauptthreads, `done` danach, spätestens nach `limit`,
    /// und nur, wenn kein neuerer Klick kam. `wanted` sagt `work`, ob es noch
    /// etwas verändern darf.
    static func inTime(click: Int, limit: Double, deliverOn: DispatchQueue = .main,
                       work: @escaping (_ wanted: @escaping () -> Bool) -> Void, _ done: @escaping () -> Void) {
        let deadline = DispatchTime.now() + limit
        var waiting = true
        let finish = {
            guard waiting else { return }
            waiting = false
            if clicks.isNewest(click) { done() }
        }
        deliverOn.asyncAfter(deadline: deadline, execute: finish)
        DispatchQueue.global(qos: .userInitiated).async {
            work { DispatchTime.now() < deadline && clicks.isNewest(click) }
            deliverOn.async(execute: finish)
        }
    }

    /// Ob `folder` als ganzer Name im Titel steht: „api“ nicht in „api-docs“.
    static func names(_ title: String, _ folder: String) -> Bool {
        let text = Array(title), name = Array(folder)
        guard !name.isEmpty, text.count >= name.count else { return false }
        let part = { (c: Character) in c.isLetter || c.isNumber || "-_.".contains(c) }
        return (0...(text.count - name.count)).contains { i in
            let end = i + name.count
            return text[i..<end].elementsEqual(name)
                && (i == 0 || !part(text[i - 1])) && (end == text.count || !part(text[end]))
        }
    }

    /// Nur, wenn genau ein Fenster den Ordner im Titel trägt. Ein Titel, der
    /// sich nicht lesen lässt (`nil`), macht das ungewiss.
    static func pick<W>(_ windows: [W], folder: String, title: (W) -> String?, wanted: () -> Bool) -> W? {
        var found: [W] = []
        for window in windows {
            guard wanted(), let text = title(window) else { return nil }
            if names(text, folder) { found.append(window) }
        }
        return found.count == 1 ? found.first : nil
    }

    /// Jede Anfrage an die Bedienungshilfen wartet höchstens 0,5 s, je Element.
    private static func raise(_ pid: Int32, folder: String, wanted: () -> Bool) {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        var value: CFTypeRef?
        guard wanted(), AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        let window = pick(windows, folder: folder, title: { window in
            AXUIElementSetMessagingTimeout(window, 0.5)
            var title: CFTypeRef?
            switch AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) {
            case .success: return title as? String ?? ""
            case .noValue, .attributeUnsupported: return ""
            default: return nil
            }
        }, wanted: wanted)
        guard let window, wanted() else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, false as CFBoolean)
        guard wanted() else { return }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
}
