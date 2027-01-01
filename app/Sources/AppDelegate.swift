import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var bar: BarController!
    private var item: NSStatusItem!
    private var settings: SettingsWindow?
    private var updater: Updater!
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
        bar.openSettings = { [weak self] page in self?.showSettings(page) }
        updater = Updater { [weak self] command in self?.bar.report(command) }
        updater.beforeRelaunch = { [weak self] in self?.bar.releaseTerminal() }
        bar.services.updateCheck = { [weak self] in self?.updater.check(manual: false) }
        bar.services.updateInstall = { [weak self] in self?.updater.install() }
        if !Measure.on {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "eyes", accessibilityDescription: "Brimsy")
            item.button?.image?.isTemplate = true
            item.menu = menu()
        }
        NSApp.mainMenu = editMenu()
        bar.services.sync(bar.prefs)
        bar.reportLogin()
        // Ein Prüfordner heißt: nie der echte Schlüsselbund.
        let testing = ProcessInfo.processInfo.environment["BRIMSY_HOME"]?.isEmpty == false
        CalendarHooks.register(keys: testing ? MemoryKeyStore() : KeychainKeyStore())
        engine.startCalendars()
        Measure.start(engine) { [weak self] in self?.bar.changed() }
        bar.changed()
        #if BRIMSY_UPDATE_TEST
        UpdateTest.engine = engine
        updater.start()
        #else
        if !Measure.on {
            updater.start()
            InstallHint.show(lang: bar.engine.state()["lang"] as? String ?? "En")
        }
        #endif
        if ProcessInfo.processInfo.environment["BRIMSY_REPORT"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Measure.mode == "terminal" ? 6 : 1.5)) { print(self.bar.windowReport); fflush(stdout) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        bar?.services.stop()
    }

    private func t(_ de: String, _ en: String) -> String {
        L10n.text(bar?.engine.state()["lang"] as? String ?? "En", de, en)
    }

    func menu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: t("Einstellungen …", "Settings…"), action: #selector(openSettingsItem), keyEquivalent: ",").target = self
        m.addItem(.separator())
        m.addItem(withTitle: t("Brimsy beenden", "Quit Brimsy"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }

    /// Ohne Menü gäbe es in Textfeldern kein Kopieren und Einfügen.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: t("Bearbeiten", "Edit"))
        let add = { (de: String, en: String, action: Selector, key: String) in
            _ = edit.addItem(withTitle: self.t(de, en), action: action, keyEquivalent: key)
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

    @objc private func openSettingsItem() { showSettings(1) }

    private func showSettings(_ page: Int) {
        if settings == nil {
            let model = SettingsModel(bar: bar)
            model.checkForUpdates = { [weak self] in self?.updater.check(manual: true) }
            settings = SettingsWindow(model: model)
            settings?.languageChanged = { [weak self] in self.map { NSApp.mainMenu = $0.editMenu() } }
        }
        settings?.show(page)
        bar.report(["cmd": "settings_opened"])
    }
}
