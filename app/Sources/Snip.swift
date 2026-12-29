import AppKit

/// Ob gerade ein Ausschnitt für ein Bildschirmfoto gewählt wird: dann liegt ein
/// Fenster von `screencapture` über einem ganzen Bildschirm. Besitzer und Maße
/// gibt die Fensterliste ohne Berechtigung her; das schwebende Vorschaubild
/// danach ist klein und zählt nicht.
enum Snip {
    private static let tools: Set<String> = ["screencapture", "screencaptureui"]

    static func running(windows: [[String: Any]], screens: [CGSize], program: (pid_t) -> String?) -> Bool {
        windows.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b),
                  screens.contains(where: { r.width >= $0.width && r.height >= $0.height }) else { return false }
            return program(pid).map { tools.contains($0) } ?? false
        }
    }

    static func running() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return running(windows: list, screens: NSScreen.screens.map(\.frame.size)) { pid in
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
            return (String(cString: path) as NSString).lastPathComponent
        }
    }
}
