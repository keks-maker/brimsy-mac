import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Die Einstellungen in eine Datei sichern und daraus laden. Was darin steht
/// und was angenommen wird, entscheidet die Brücke; hier sind Dialoge und
/// Datei.
extension SettingsModel {
    /// Mehr als die Datei haben darf (`settings_file::MAX_BYTES`), um ein Byte.
    static let fileLimit = 1024 * 1024 + 1

    /// Sichert nach `url`; zurück: "saved" oder "not_saved". Nie zu den Daten
    /// von Brimsy, sonst läge die Datei über den Einstellungen selbst.
    func saveSettings(to url: URL) -> String {
        let real = { (u: URL) in u.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() }
        if (real(url.deletingLastPathComponent()) + "/").hasPrefix(real(MacPrefs.directory) + "/") { return "not_saved" }
        do {
            try Data(bar.engine.exportSettings().utf8).write(to: url, options: .atomic)
            return "saved"
        } catch {
            return "not_saved"
        }
    }

    /// Lädt `url`; zurück, was daraus wurde.
    func loadSettings(from url: URL) -> String {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let file = try? FileHandle(forReadingFrom: url) else { return "not_read" }
        defer { try? file.close() }
        let data: Data
        do {
            data = try file.read(upToCount: Self.fileLimit) ?? Data()
        } catch {
            return "not_read"
        }
        let outcome = bar.engine.importSettings(data)
        if outcome == "loaded" {
            bar.services.sync(bar.prefs)
            bar.changed()
            reload()
        }
        return outcome
    }

    func chooseSaveFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = t("Brimsy-Einstellungen", "Brimsy settings") + ".json"
        choose(panel) { [weak self] url in self?.saveSettings(to: url) }
    }

    func chooseLoadFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        choose(panel) { [weak self] url in self?.loadSettings(from: url) }
    }

    private func choose(_ panel: NSSavePanel, _ use: @escaping (URL) -> String?) {
        guard fileStep != "busy" else { return }
        fileStep = "busy"
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            self?.fileStep = answer == .OK ? panel.url.flatMap(use) : nil
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            panel.begin(completionHandler: done)
        }
    }
}

extension SettingsView {
    /// Was in der Zeile der Einstellungsdatei steht.
    func fileStatus(_ step: String?) -> String {
        switch step {
        case "busy": return t("Wählen Sie eine Datei…", "Choose a file…")
        case "saved": return t("Kopie gespeichert", "Copy saved")
        case "not_saved": return t("Dort konnte nicht gespeichert werden", "It could not be saved there")
        case "loaded": return t("Einstellungen geladen", "Settings loaded")
        case "not_ours": return t("Das ist keine Einstellungsdatei von Brimsy", "That is not a Brimsy settings file")
        case "broken": return t("Die Datei ist beschädigt", "The file is damaged")
        case "too_large": return t("Die Datei ist zu groß", "The file is too large")
        case "newer": return t("Die Datei stammt aus einem neueren Brimsy", "It comes from a newer Brimsy")
        case "not_read": return t("Die Datei konnte nicht gelesen werden", "The file could not be read")
        case "no_copy": return t("Nichts geändert: keine Kopie möglich", "Nothing changed: no copy could be made")
        default: return t("Zum Aufbewahren oder für einen anderen Mac oder PC", "To keep them or move them to another Mac or PC")
        }
    }

    func settingsFileCard() -> Card {
        Card(rows: [
            Row(t("Einstellungsdatei", "Settings file"), hint: fileStatus(model.fileStep)) {
                HStack(spacing: 8) {
                    Button(t("Kopie speichern", "Save a copy")) { model.chooseSaveFile() }
                    Button(t("Laden", "Load")) { model.chooseLoadFile() }
                }
                .disabled(model.fileStep == "busy")
            },
            note("Die Datei enthält, wie Brimsy aussieht und sich verhält. Persönliches steht nicht darin: keine Aufgaben, Notizen oder Zwischenablage und keine Namen, die Sie eingegeben haben. Beim Laden bleibt, was zu diesem Mac gehört, unverändert: der Monitor, der Start bei der Anmeldung, verbundene Helfer, Rex, was eine Freigabe braucht und was online geht. Vorher wird eine Kopie Ihrer Einstellungen im Datenordner abgelegt.",
                 "The file holds how Brimsy looks and behaves. Nothing personal is in it: no tasks, notes or clipboard, and no names you typed. When you load one, what belongs to this Mac stays as it is: the display, starting at login, connected helpers, Rex, what needs a permission and what goes online. A copy of your settings is kept in the data folder first."),
        ])
    }
}
