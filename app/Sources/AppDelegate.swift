import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var bar: BarController!
    private var item: NSStatusItem!
    private var settings: SettingsWindow?
    private var terminate: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let engine = Engine.live(now: CACurrentMediaTime())
        guard engine.listen() else {
            // Es läuft schon ein Brimsy.
            NSApp.terminate(nil)
            return
        }
        bar = BarController(engine: engine)
        // Auch bei `kill` geordnet beenden, damit der Adapter nicht zurückbleibt.
        signal(SIGTERM, SIG_IGN)
        terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate?.setEventHandler { NSApp.terminate(nil) }
        terminate?.resume()
        bar.openSettings = { [weak self] agents in self?.showSettings(agents: agents) }
        if !Measure.on {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "eyes", accessibilityDescription: "Brimsy")
            item.button?.image?.isTemplate = true
            item.menu = menu()
        }
        NSApp.mainMenu = editMenu()
        bar.services.sync(bar.prefs)
        bar.reportLogin()
        Measure.start(engine) { [weak self] in self?.bar.changed() }
        bar.changed()
        if ProcessInfo.processInfo.environment["BRIMSY_REPORT"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Measure.mode == "terminal" ? 6 : 1.5)) { print(self.bar.windowReport); fflush(stdout) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        bar?.services.stop()
    }

    var german: Bool { (bar?.engine.state()["lang"] as? String) == "De" }

    func menu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: german ? "Einstellungen …" : "Settings…", action: #selector(openSettingsItem), keyEquivalent: ",").target = self
        m.addItem(.separator())
        m.addItem(withTitle: german ? "Brimsy beenden" : "Quit Brimsy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }

    /// Ohne Menü gäbe es in Textfeldern kein Kopieren und Einfügen.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: german ? "Bearbeiten" : "Edit")
        let add = { (de: String, en: String, action: Selector, key: String) in
            _ = edit.addItem(withTitle: self.german ? de : en, action: action, keyEquivalent: key)
        }
        add("Widerrufen", "Undo", Selector(("undo:")), "z")
        add("Ausschneiden", "Cut", #selector(NSText.cut(_:)), "x")
        add("Kopieren", "Copy", #selector(NSText.copy(_:)), "c")
        add("Einsetzen", "Paste", #selector(NSText.paste(_:)), "v")
        add("Alles auswählen", "Select All", #selector(NSText.selectAll(_:)), "a")
        add("Fenster schließen", "Close Window", #selector(NSWindow.performClose(_:)), "w")
        let menu = NSMenu(), item = NSMenuItem()
        item.submenu = edit
        menu.addItem(item)
        return menu
    }

    @objc private func openSettingsItem() { showSettings(agents: false) }

    private func showSettings(agents: Bool) {
        if settings == nil { settings = SettingsWindow(model: SettingsModel(bar: bar)) }
        settings?.show(agents: agents)
    }
}
