import AppKit
import CoreGraphics

/// Die Notch sitzt mittig am oberen Rand; die Menüleiste begrenzt nur ihre
/// Breite zugeklappt (docs/PLAN.md, „Lage und Menüleiste“).
enum NotchLayout {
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
