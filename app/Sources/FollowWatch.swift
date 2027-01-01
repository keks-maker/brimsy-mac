import AppKit

/// Wem die Notch nachkommt; steht in `MacPrefs.monitor`.
enum FollowKind: String {
    case mouse, work
}

extension NSScreen {
    /// Die Lage, wie die Brücke Bildschirme unterscheidet (links, unten,
    /// rechts, oben; nur die Gleichheit zählt).
    var followRect: [Int] { [Int(frame.minX), Int(frame.minY), Int(frame.maxX), Int(frame.maxY)] }
}

/// Wo der Benutzer ist, für die Notch, die ihm nachkommt (`services/follow.rs`
/// der Vorlage). Läuft nur, solange so gewählt ist und es mehr als einen
/// Bildschirm gibt; ohne neue Erlaubnis und ohne Zeitgeber im Stillstand.
final class FollowWatch {
    /// Nach einer Mausbewegung so lange nicht zuhören (`NAP_MS`).
    static let nap: TimeInterval = 0.15
    private(set) var kind: FollowKind?
    /// Der Benutzer kann jetzt woanders sein.
    var moved: () -> Void = {}
    private var monitors: [Any] = []

    func set(_ new: FollowKind?) {
        guard new != kind else { return }
        kind = new
        stop()
        listen()
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// Zur Maus: jede Bewegung. Zum Arbeiten: das Loslassen, denn ein
    /// verschobenes oder angeklicktes Fenster meldet sich ohne
    /// Bedienungshilfen nicht.
    private func listen() {
        guard let kind, monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = kind == .mouse
            ? [.mouseMoved, .leftMouseDragged, .rightMouseDragged] : [.leftMouseUp]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.input() },
            NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
                self?.input()
                return e
            },
        ].compactMap { $0 }
    }

    private func input() {
        guard kind == .mouse else { return moved() }
        guard !monitors.isEmpty else { return }
        moved()
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.nap) { [weak self] in
            guard let self, monitors.isEmpty, self.kind == .mouse else { return }
            listen()
            moved()
        }
    }

    /// Der Bildschirm, auf dem `p` liegt. Ganz oben ist `p.y` gleich `maxY`.
    static func index(of p: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { p.x >= $0.minX && p.x < $0.maxX && p.y > $0.minY && p.y <= $0.maxY }
    }

    /// Der Bildschirm des vordersten Fensters von `pid`. `windows` wie aus
    /// der Fensterliste (vorne zuerst, von oben links gezählt).
    static func index(ofFront windows: [[String: Any]], pid: pid_t, frames: [CGRect]) -> Int? {
        guard let primary = frames.first else { return nil }
        for w in windows {
            guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { continue }
            let at = CGRect(x: r.minX, y: primary.maxY - r.maxY, width: r.width, height: r.height)
            return index(of: CGPoint(x: at.midX, y: at.midY), in: frames) ?? closest(to: at, in: frames)
        }
        return nil
    }

    /// Für ein Fenster, dessen Mitte auf keinem Bildschirm liegt: der, auf dem
    /// am meisten von ihm ist, sonst der nächste.
    private static func closest(to r: CGRect, in frames: [CGRect]) -> Int? {
        func shown(_ f: CGRect) -> CGFloat {
            let part = f.intersection(r)
            return part.isNull ? 0 : part.width * part.height
        }
        func away(_ f: CGRect) -> CGFloat {
            hypot(max(f.minX - r.midX, 0, r.midX - f.maxX), max(f.minY - r.midY, 0, r.midY - f.maxY))
        }
        return frames.indices.min { (-shown(frames[$0]), away(frames[$0])) < (-shown(frames[$1]), away(frames[$1])) }
    }

    /// Wo der Benutzer gerade ist; `nil`: unbekannt (etwa nur der Schreibtisch).
    static func screen(_ kind: FollowKind) -> NSScreen? {
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        switch kind {
        case .mouse:
            return index(of: NSEvent.mouseLocation, in: frames).map { screens[$0] }
        case .work:
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] else { return nil }
            return index(ofFront: list, pid: pid, frames: frames).map { screens[$0] }
        }
    }
}
