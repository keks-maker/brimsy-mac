import AppKit
import CoreGraphics

/// Die Notch sitzt mittig am oberen Rand; die Menüleiste begrenzt nur ihre
/// Breite zugeklappt.
enum NotchLayout {
    /// Größtes Terminal in Punkten: die nutzbare Fläche des Monitors mit
    /// Rand, abzüglich Aussparung, Kopfzeile und Rändern der Form (`scale`
    /// Punkte je Einheit der Brücke, wie in `bridge/src/engine/terminal.rs`).
    /// Die feste, angenehme Größe der Notch mit Terminal samt Kopfzeile.
    static let terminalSize = CGSize(width: 1100, height: 700)

    /// Der Platz für das Terminal: die feste Größe, nie über den Monitor.
    static func terminalArea(frame: CGRect, visible: CGRect, bar: CGFloat, notch: CGFloat, scale: CGFloat) -> CGSize {
        let limit = terminalLimit(frame: frame, visible: visible, bar: bar, notch: notch, scale: scale)
        return CGSize(width: min(terminalSize.width - 20 * scale, limit.width),
                      height: min(terminalSize.height - 52 * scale, limit.height))
    }

    static func terminalLimit(frame: CGRect, visible: CGRect, bar: CGFloat, notch: CGFloat, scale: CGFloat) -> CGSize {
        let width = min(visible.width - 32, frame.width - 40 * scale) - 20 * scale
        // Unten bleibt Rand; die Brücke rechnet ab der Menüleiste.
        let height = min(frame.maxY - visible.minY - notch - 16, frame.height - bar - 10 * scale) - 52 * scale
        return CGSize(width: max(width, 200), height: max(height, 120))
    }

    /// Fenster und Körper der Form in Punkten (Ursprung unten links), aus den
    /// Maßen der Brücke mal `scale`. AppKit rundet eine krumme Fensterhöhe
    /// auf, die Zeichnung hängt aber an der Oberkante: deshalb hier schon
    /// aufrunden und den Körper von oben messen, sonst fehlt dem Glas ein Streifen.
    static func surface(size: CGSize, body: CGSize, scale k: CGFloat) -> (window: CGSize, body: CGRect) {
        // Die Toleranz fängt Rechenreste der Fließkommazahlen ab.
        let window = CGSize(width: size.width * k, height: (size.height * k - 0.001).rounded(.up))
        let rect = CGRect(x: (window.width - body.width * k) / 2, y: window.height - body.height * k,
                          width: body.width * k, height: body.height * k)
        return (window, rect)
    }

    /// Ein Punkt des Bildschirms in den Maßen der Brücke: ab der linken
    /// oberen Ecke der Fläche.
    static func local(_ p: CGPoint, window: CGRect, scale k: CGFloat) -> CGPoint {
        CGPoint(x: (p.x - window.minX) / k, y: (window.maxY - p.y) / k)
    }

    /// Höhe des Streifens am oberen Rand, an dem die versteckte Notch den
    /// Zeiger spürt (`HIDDEN_HIT` der Vorlage).
    static let edge: CGFloat = 3

    /// Wo die versteckte Notch den Zeiger spürt: der Streifen, neben einer
    /// echten Notch (`cutout` Punkte hoch) diese selbst.
    static func edgeZone(screen: CGRect, center: CGFloat, width: CGFloat, cutout: CGFloat, scale k: CGFloat) -> CGRect {
        let h = max(cutout, edge * k)
        return CGRect(x: screen.minX + center - width / 2, y: screen.maxY - h, width: width, height: h)
    }

    /// Ganz oben ist der Zeiger genau auf der Oberkante: die zählt mit.
    static func inEdge(_ p: CGPoint, _ zone: CGRect) -> Bool {
        p.x >= zone.minX && p.x <= zone.maxX && p.y >= zone.minY && p.y <= zone.maxY
    }

    /// Ohne Bedienungshilfen.
    static let fallback: CGFloat = 250
    /// Schmaler als die Figur allein wird sie nie.
    static let minimum: CGFloat = 80

    /// Alle Werte in Punkten ab dem linken Rand des Monitors.
    static func maxWidth(center: CGFloat, menuEnd: CGFloat?, statusStart: CGFloat?, margin: CGFloat = 2) -> CGFloat {
        if menuEnd == nil, statusStart == nil { return fallback }
        let left = menuEnd.map { center - $0 - margin } ?? fallback / 2
        let right = statusStart.map { $0 - center - margin } ?? fallback / 2
        return max(2 * min(left, right), minimum)
    }
}

/// Welches App-Menü auf welchem Monitor steht: ein inaktiver Monitor zeigt das
/// Menü der dort zuletzt aktiven App.
struct MenuMemory: Equatable {
    private struct Entry: Equatable {
        var pid: Int32
        var width: CGFloat
    }

    private var screens: [String: Entry] = [:]

    mutating func record(_ screen: String, pid: Int32, width: CGFloat) {
        screens[screen] = Entry(pid: pid, width: width)
    }

    /// Die App ist beendet: was jetzt dort steht, ist unbekannt.
    mutating func forget(_ pid: Int32) {
        screens = screens.filter { $0.value.pid != pid }
    }

    /// Unbekannt: der breiteste bekannte Wert.
    func width(_ screen: String) -> CGFloat? {
        screens[screen]?.width ?? screens.values.map(\.width).max()
    }
}

/// Was beim Hinausziehen erlaubt ist: Kopieren und Verknüpfen, nie Verschieben.
enum DragRule {
    static let out: NSDragOperation = [.copy, .link]
}
