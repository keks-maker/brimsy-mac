import AppKit

/// Aus dem Ordner Downloads, vom Schreibtisch, von einem Abbild oder aus der
/// Kopie, die macOS für eine frisch geladene App anlegt, funktionieren weder
/// das Aktualisieren noch die Hooks verlässlich: Sie zeigen auf einen Pfad,
/// der verschwindet. Brimsy sagt das und verschiebt selbst nichts.
enum InstallHint {
    static func unsteady(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = app.standardizedFileURL.path
        if path.contains("/AppTranslocation/") { return true }
        if ["Downloads", "Desktop"].contains(where: { path.hasPrefix(home.appendingPathComponent($0).path + "/") }) {
            return true
        }
        return (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    static func show(lang: String) {
        guard unsteady(Bundle.main.bundleURL) else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text(lang, "Brimsy in den Ordner Programme legen", "Move Brimsy to Applications")
        alert.informativeText = L10n.text(lang, "Aktualisieren und die Verbindung zu KI-Helfern brauchen Brimsy an einem festen Ort. Beenden Sie es, ziehen Sie es in den Ordner Programme und öffnen Sie es von dort.",
                                  "Updates and the connection to AI helpers need Brimsy to stay in one place. Quit it, drag it into the Applications folder and open it from there.")
        alert.addButton(withTitle: L10n.text(lang, "Programme öffnen und beenden", "Open Applications and quit"))
        alert.addButton(withTitle: L10n.text(lang, "Trotzdem verwenden", "Use it anyway"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            NSApp.terminate(nil)
        }
    }
}
