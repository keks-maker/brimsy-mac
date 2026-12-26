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
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "eyes", accessibilityDescription: "Brimsy")
        item.button?.image?.isTemplate = true
        item.menu = menu()
        bar.services.sync(bar.prefs)
        bar.changed()
        if ProcessInfo.processInfo.environment["BRIMSY_REPORT"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print(self.bar.windowReport); fflush(stdout) }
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

    @objc private func openSettingsItem() { showSettings(agents: false) }

    private func showSettings(agents: Bool) {
        if settings == nil { settings = SettingsWindow(model: SettingsModel(bar: bar)) }
        settings?.show(agents: agents)
    }
}
