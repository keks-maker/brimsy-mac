import AppKit

/// Woran eine Datei in der Luft zu erkennen ist: Die Maustaste ist unten, und
/// die Zieh-Zwischenablage hat seit dem Drücken neu etwas mit einer Datei
/// bekommen. Fenster ziehen ändert sie nicht, Text ziehen bringt keine Datei.
struct DragSense {
    /// Der letzte Stand der Zwischenablage, der schon beurteilt ist.
    private(set) var seen: Int

    init(seen: Int = 0) { self.seen = seen }

    /// Taste gedrückt oder losgelassen: was bis hier darin liegt, ist alt.
    mutating func settle(_ count: Int) { seen = count }

    /// Die Maus zieht: ob damit gerade eine Datei in die Luft ging.
    /// Gefragt wird je neuem Stand nur einmal.
    mutating func moved(_ count: Int, hasFile: () -> Bool) -> Bool {
        guard count != seen else { return false }
        seen = count
        return hasFile()
    }
}

/// Merkt, dass irgendwo eine Datei gezogen wird (`file_drag.rs` der Vorlage).
/// Gehört wird nur auf Mausereignisse, ohne eine neue Freigabe; der kurze
/// Takt läuft nur, solange die Datei in der Luft ist.
final class FileDragWatch {
    /// `true`: sie ist noch in der Luft (immer wieder, mit jeder Bewegung);
    /// `false`: vorbei.
    var onDrag: (Bool) -> Void = { _ in }
    /// Wie lange gewartet wird, bevor die Notch hervorkommt (`CARRY_WAIT_MS`).
    static let wait = 0.15
    private let board = NSPasteboard(name: .drag)
    private var sense = DragSense()
    private var monitor: Any?
    private var timer: Timer?
    private var out = false

    var running: Bool { monitor != nil }

    func start() {
        guard monitor == nil else { return }
        sense.settle(board.changeCount)
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
            self?.saw(e.type)
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        end()
    }

    private func saw(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDragged:
            if timer != nil {
                if out { onDrag(true) }
            } else if sense.moved(board.changeCount, hasFile: { board.availableType(from: [.fileURL]) != nil }) {
                begin()
            }
        case .leftMouseUp:
            end()
            sense.settle(board.changeCount)
        default:
            sense.settle(board.changeCount)
        }
    }

    private func begin() {
        let t = Timer(timeInterval: Self.wait, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Nicht jedes Loslassen kommt als Ereignis an.
            if NSEvent.pressedMouseButtons & 1 == 0 { return end() }
            out = true
            onDrag(true)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func end() {
        timer?.invalidate()
        timer = nil
        guard out else { return }
        out = false
        // Erst soll ein Ablegen auf der Notch ankommen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !out else { return }
            onDrag(false)
        }
    }
}
