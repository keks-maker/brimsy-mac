import AppKit
import CryptoKit
import ImageIO

/// NSPasteboard kennt kein Ereignis: `changeCount` wird selten verglichen (eine
/// Zahl), nur bei eingeschalteter Seite und wachem Bildschirm.
final class ClipboardService {
    var onText: (String) -> Void = { _ in }
    /// Breite, Höhe, Prüfsumme, Dateiname.
    var onImage: (Int, Int, UInt64, String) -> Void = { _, _, _, _ in }
    var keepImages = true

    let pasteboard: NSPasteboard
    private let directory: () -> URL
    private var timer: Timer?
    private var seen = 0
    /// So lange darf ein Programm seine Markierung nachreichen.
    var settle: TimeInterval = 0.4
    private var asleep = false
    private var wanted = false

    init(pasteboard: NSPasteboard, directory: @escaping () -> URL) {
        self.pasteboard = pasteboard
        self.directory = directory
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = true
            self?.schedule()
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = false
            self?.schedule()
        }
    }

    /// Für Prüfläufe ein eigenes Pasteboard (`BRIMSY_PASTEBOARD`).
    static var configured: NSPasteboard {
        let name = ProcessInfo.processInfo.environment["BRIMSY_PASTEBOARD"] ?? ""
        return name.isEmpty ? .general : NSPasteboard(name: NSPasteboard.Name(name))
    }

    func start() {
        // Was vor dem Einschalten kopiert wurde, bleibt draußen.
        if !wanted { seen = pasteboard.changeCount }
        wanted = true
        schedule()
    }

    func stop() {
        wanted = false
        schedule()
    }

    var polling: Bool { timer != nil }

    /// Wie oft bisher kopiert wurde; sagt nichts über den Inhalt.
    var changes: Int { pasteboard.changeCount }

    private func schedule() {
        let run = wanted && !asleep
        if run, timer == nil {
            let t = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.check() }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !run {
            timer?.invalidate()
            timer = nil
        }
    }

    func check() {
        // Ohne Einschalten wird die Zwischenablage nicht einmal angesehen.
        guard wanted, pasteboard.changeCount != seen else { return }
        seen = pasteboard.changeCount
        guard settle > 0 else { return take() }
        let count = seen
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self] in
            // Inzwischen neu kopiert oder abgeschaltet: der nächste Blick gilt.
            guard let self, wanted, pasteboard.changeCount == count else {
                if let self, wanted { seen = -1 }
                return
            }
            take()
        }
    }

    private func take() {
        switch ClipboardReader.read(pasteboard) {
        case .text(let s): onText(s)
        case .image(let data):
            if keepImages { store(data) }
        case .skipped, .nothing: break
        }
    }

    private func store(_ data: Data) {
        guard let kept = Self.keep(data, in: directory()) else { return }
        onImage(kept.width, kept.height, kept.hash, kept.name)
    }

    /// Größere Bilder behält der Verlauf nicht.
    private static let limit = 40_000_000

    /// Ein Bild als PNG in `dir`; der Name ist seine Prüfsumme.
    static func keep(_ data: Data, in dir: URL) -> (width: Int, height: Int, hash: UInt64, name: String)? {
        guard data.count < limit, let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let digest = SHA256.hash(data: png)
        let hash = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } >> 1
        let name = String(format: "%016llx.png", hash)
        guard write(png, to: dir, name: name) else { return nil }
        return (rep.pixelsWide, rep.pixelsHigh, hash, name)
    }

    /// Wie `keep`, aber ein Bildschirmfoto über der Grenze (große Bildschirme)
    /// wird verkleinert behalten; gemeldet wird seine wirkliche Größe.
    static func keepShot(_ data: Data, in dir: URL) -> (width: Int, height: Int, hash: UInt64, name: String)? {
        if data.count < limit { return keep(data, in: dir) }
        let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceThumbnailMaxPixelSize: 2560]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = size[kCGImagePropertyPixelWidth] as? Int,
              let height = size[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, small as CFDictionary),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let kept = keep(png, in: dir) else { return nil }
        return (width, height, kept.hash, kept.name)
    }

    /// Nur für den Eigentümer lesbar: Ordner 0700, Datei 0600.
    static func write(_ data: Data, to dir: URL, name: String) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let file = dir.appendingPathComponent(name)
        try? fm.removeItem(at: file)
        return fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    func copy(text: String) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, ClipboardReader.ownType], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: ClipboardReader.ownType)
    }

    /// Eine Kopie als Bild, mehrere als Dateien.
    func copy(images paths: [String]) {
        pasteboard.clearContents()
        let urls = paths.map { URL(fileURLWithPath: $0) }
        if urls.count == 1, let png = try? Data(contentsOf: urls[0]) {
            pasteboard.declareTypes([.png, ClipboardReader.ownType], owner: nil)
            pasteboard.setData(png, forType: .png)
        } else {
            pasteboard.writeObjects(urls as [NSURL])
            pasteboard.addTypes([ClipboardReader.ownType], owner: nil)
        }
        pasteboard.setData(Data(), forType: ClipboardReader.ownType)
    }
}
