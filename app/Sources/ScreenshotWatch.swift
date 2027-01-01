import AppKit
import CryptoKit
import UniformTypeIdentifiers

/// Neue Bildschirmfotos: macOS kennzeichnet seine Dateien, und die
/// Dateiereignisse des Ablageorts melden sie, ohne Umweg über Spotlight (das
/// später meldet und nicht jeden Ordner durchsucht). Nur Ereignisse, nichts
/// wird abgefragt. In Ordner, die macOS schützt (Schreibtisch, Dokumente,
/// Downloads, externe Platten), sieht Brimsy nur mit Freigabe: gefragt wird
/// beim Einschalten, und bei einem neuen solchen Ablageort erst auf einen Klick.
final class ScreenshotWatch {
    var onShot: (URL) -> Void = { _ in }
    /// Was der Zugriff auf den Ordner macht, hat sich geändert.
    var onAccess: () -> Void = {}
    /// macOS lehnt den Ordner ab.
    private(set) var denied = false
    /// Ein neuer geschützter Ordner: gefragt wird erst mit `ask`.
    private(set) var waiting = false
    /// Der Ordner, nach dem macOS schon gefragt hat.
    var known: String?
    var onKnown: (String) -> Void = { _ in }
    var list: (URL) throws -> Void
    var isProtected: (URL) -> Bool = ScreenshotWatch.protected

    /// Der Ordner, in den macOS seine Fotos legt.
    let folder: () -> URL
    private var stream: FSEventStreamRef?
    private var since = Date.distantPast
    /// Schon gemeldete Fotos: Inode (umbenannt) und Entstehungszeit (kopiert
    /// oder sicher gesichert bleibt sie, die Inode nicht).
    private var seen: Set<UInt64> = []
    private var born: Set<Date> = []
    /// Ihre Inhalte: `cp` macht Datei und Zeit neu. Gefragt abseits des
    /// Hauptfadens.
    private var contents: Set<SHA256Digest> = []
    private let lock = NSLock()
    private var active: Any?
    /// Der Ordner, um den es gerade geht.
    private var asked: URL?

    init(folder: @escaping () -> URL = ScreenshotWatch.systemFolder,
         list: @escaping (URL) throws -> Void = { _ = try FileManager.default.contentsOfDirectory(atPath: $0.path) }) {
        self.folder = folder
        self.list = list
        // Zurück aus den Systemeinstellungen: vielleicht geht es jetzt.
        active = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                        object: nil, queue: .main) { [weak self] _ in
            self?.folderMayHaveChanged()
        }
    }

    deinit {
        stop()
        active.map(NotificationCenter.default.removeObserver)
    }

    /// Ohne eigene Wahl im Fenster ⌘⇧5 ist es der Schreibtisch.
    static func systemFolder() -> URL {
        let set = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? ""
        return set.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
            : URL(fileURLWithPath: (set as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Ein eben gemachtes Bild im eingestellten Ordner; Aufnahmen als Video
    /// und ältere Fotos, die hineinwandern, zählen nicht.
    static func accepts(_ file: URL, created: Date, folder: URL, since: Date, now: Date) -> Bool {
        let parent = { (u: URL) in u.resolvingSymlinksInPath().standardizedFileURL.path }
        return parent(file.deletingLastPathComponent()) == parent(folder)
            && created >= since && now.timeIntervalSince(created) < 600
            && UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true
    }

    func start() {
        let dir = folder()
        if asked == dir { return }
        stop()
        asked = dir
        if let known, known != dir.path, isProtected(dir) {
            waiting = true
            onAccess()
        } else {
            check(dir)
        }
    }

    /// Der Klick auf „Zugriff erlauben“ oder auf den Schalter.
    func ask() {
        guard waiting, let asked else { return }
        waiting = false
        check(asked)
    }

    /// Bei geschützten Ordnern fragt macOS hier, beim ersten Mal; die Antwort
    /// kann dauern. Nach einer Ablehnung fragt macOS nicht noch einmal.
    private func check(_ dir: URL) {
        DispatchQueue.global(qos: .utility).async { [weak self, list] in
            var refused = false
            do {
                try list(dir)
            } catch let e as CocoaError where e.code == .fileReadNoPermission {
                refused = true
            } catch {}
            DispatchQueue.main.async {
                guard let self, self.asked == dir else { return }
                self.known = dir.path
                self.onKnown(dir.path)
                self.denied = refused
                if !refused, self.stream == nil { self.listen(dir) }
                self.onAccess()
            }
        }
    }

    /// Der Ablageort lässt sich unter ⇧⌘5 jederzeit ändern und die Freigabe
    /// in den Systemeinstellungen, ohne dass macOS es meldet: beim
    /// Programmwechsel nachgesehen, sonst passiert nichts.
    func folderMayHaveChanged() {
        guard let asked else { return }
        if asked != folder() {
            start()
        } else if denied {
            check(asked)
        }
    }

    func stop() {
        asked = nil
        denied = false
        waiting = false
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        seen = []
        born = []
        lock.withLock { contents = [] }
    }

    /// Ob dieser Inhalt noch nicht gemeldet wurde; von jedem Faden.
    func isNew(_ content: Data) -> Bool {
        let digest = SHA256.hash(data: content)
        return lock.withLock { contents.insert(digest).inserted }
    }

    /// Ordner, nach denen macOS fragt, bevor ein Programm hineinsehen darf.
    static func protected(_ dir: URL) -> Bool {
        let path = dir.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        return path.hasPrefix("/Volumes/")
            || ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"].contains {
                path == "\(home)/\($0)" || path.hasPrefix("\(home)/\($0)/")
            }
    }

    var running: Bool { stream != nil }

    private func listen(_ dir: URL) {
        since = Date()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        // `stop` entwertet den Strom auf dem Hauptfaden, auf dem er meldet:
        // danach kommt kein Aufruf mehr.
        guard let new = FSEventStreamCreate(nil, { _, info, count, paths, _, _ in
            guard let info else { return }
            let watch = Unmanaged<ScreenshotWatch>.fromOpaque(info).takeUnretainedValue()
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            for path in list.prefix(count) { watch.changed(URL(fileURLWithPath: path)) }
        }, &context, [dir.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0,
        FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(new, .main)
        FSEventStreamStart(new)
        stream = new
    }

    /// Ein Ereignis an `file`: ein Foto ist es mit dem Kennzeichen von macOS.
    /// Die versteckte Datei, in die macOS erst schreibt, zählt nicht.
    private func changed(_ file: URL) {
        guard !file.lastPathComponent.hasPrefix("."),
              getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0 else { return }
        take(file)
    }

    func take(_ file: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let created = attributes[.creationDate] as? Date,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              Self.accepts(file, created: created, folder: folder(), since: since.addingTimeInterval(-1), now: Date())
        else { return }
        // Umbenannt bleibt es dasselbe Foto.
        let renamed = !seen.insert(inode).inserted
        let rewritten = !born.insert(created).inserted
        if !renamed, !rewritten { onShot(file) }
    }

    /// Ob macOS nach der Aufnahme erst die schwebende Vorschau zeigt
    /// („Optionen“ unter ⇧⌘5). Die Datei sichert es dann erst, wenn die
    /// Vorschau weg ist. Nur gelesen, nie geändert.
    static func floatingPreview(_ set: Any? = UserDefaults(suiteName: "com.apple.screencapture")?.object(forKey: "show-thumbnail")) -> Bool {
        (set as? Bool) ?? true
    }
}
