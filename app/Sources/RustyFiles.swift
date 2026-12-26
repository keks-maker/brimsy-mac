import AppKit

/// Liest, wie Rusty Files gerade aussieht (nur lesen), und meldet Änderungen
/// ohne Nachfragen über KVO.
final class RustyFiles: NSObject {
    static let bundleID = "com.rustyfiles.mac"
    static let keys = ["theme", "material", "surfaceWash", "accent", "fontFamily", "textPercent"]

    var onChange: () -> Void = {}
    private let defaults: UserDefaults?
    private var watching = false

    init(domain: String = RustyFiles.bundleID) {
        defaults = UserDefaults(suiteName: domain)
    }

    deinit { stop() }

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    func start() {
        guard !watching, let defaults else { return }
        watching = true
        Self.keys.forEach { defaults.addObserver(self, forKeyPath: $0, options: [], context: nil) }
    }

    func stop() {
        guard watching, let defaults else { return }
        watching = false
        Self.keys.forEach { defaults.removeObserver(self, forKeyPath: $0) }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [weak self] in self?.onChange() }
    }

    struct Look: Equatable {
        var dark: Bool
        var black: Bool
        /// "glass", "finder" oder "solid".
        var material: String
        var surface: Int
        /// "#RRGGBB" oder leer: der Akzent des Systems.
        var accent: String
        var font: String
        var textScale: CGFloat

        func command(systemAccent: String) -> [String: Any] {
            ["cmd": "rusty", "dark": dark, "black": black, "material": material, "surface": surface,
             "accent": accent, "system_accent": systemAccent]
        }
    }

    /// Die Werte mit denselben Vorgaben wie in Rusty Files.
    func look(systemDark: Bool) -> Look {
        let text = { [defaults] (k: String, fallback: String) in defaults?.string(forKey: k) ?? fallback }
        let number = { [defaults] (k: String, fallback: Int) in defaults?.object(forKey: k) as? Int ?? fallback }
        let theme = text("theme", "system")
        return Look(dark: theme == "dark" || theme == "black" || (theme == "system" && systemDark), black: theme == "black",
                    material: ["finder", "solid"].contains(text("material", "glass")) ? text("material", "glass") : "glass",
                    surface: min(max(number("surfaceWash", 50), 0), 100), accent: text("accent", ""),
                    font: text("fontFamily", ""), textScale: CGFloat(min(max(number("textPercent", 100), 80), 130)) / 100)
    }

    /// Zeigt `path` in Rusty Files, ohne es im Finder.
    static func reveal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if let app = appURL {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

extension NSColor {
    var hex: String {
        guard let c = usingColorSpace(.sRGB) else { return "" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}
