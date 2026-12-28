import Foundation

/// Der Ordner Downloads: meldet nur, dass sich darin etwas getan hat. Ohne
/// Takt; abgeschaltet läuft nichts und der Ordner wird nicht angefasst.
final class DownloadsWatch {
    var onStart: (String) -> Void = { _ in }
    var onChange: () -> Void = {}
    var onStop: () -> Void = {}
    /// macOS hat den Zugriff abgelehnt.
    private(set) var denied = false
    /// Es gibt den Ordner (gerade) nicht.
    private(set) var missing = false

    enum Access { case ok, denied, missing }

    private let folder: URL?
    private var wanted = false
    private var asking = false
    private var source: DispatchSourceFileSystemObject?
    /// Solange der Ordner fehlt: der nächste vorhandene darüber.
    private var above: DispatchSourceFileSystemObject?

    init(folder: URL? = DownloadsWatch.standardFolder()) {
        self.folder = folder
    }

    /// Mit eigenem Datenordner (Tests, Bilder) nie der echte.
    static func standardFolder(_ env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let own = env["BRIMSY_DOWNLOADS"] { return URL(fileURLWithPath: own) }
        if env["BRIMSY_HOME"] != nil { return nil }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    /// Liest den Ordner einmal; dabei fragt macOS. Wartet auf die Antwort,
    /// deshalb nicht auf dem Hauptfaden.
    static func ask(_ folder: URL?, _ done: @escaping (Access) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var access = Access.denied
            if let folder {
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil {
                    access = .ok
                } else if !exists(folder) {
                    access = .missing
                }
            }
            DispatchQueue.main.async { done(access) }
        }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func start() {
        wanted = true
        guard source == nil, above == nil, !asking, let folder else { return }
        asking = true
        Self.ask(folder) { [weak self] access in
            guard let self else { return }
            asking = false
            denied = access == .denied
            missing = access == .missing
            guard wanted, source == nil else { return }
            switch access {
            case .ok: watch(folder)
            case .missing: wait(for: folder)
            case .denied: break
            }
        }
    }

    func stop() {
        wanted = false
        denied = false
        missing = false
        above?.cancel()
        above = nil
        guard let s = source else { return }
        s.cancel()
        source = nil
        onStop()
    }

    private func events(_ url: URL, _ mask: DispatchSource.FileSystemEvent,
                        _ handle: @escaping (DispatchSource.FileSystemEvent) -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        s.setEventHandler { [weak s] in if let s, !s.isCancelled { handle(s.data) } }
        s.setCancelHandler { close(fd) }
        s.resume()
        return s
    }

    private func watch(_ folder: URL) {
        let gone: DispatchSource.FileSystemEvent = [.delete, .rename, .revoke]
        source = events(folder, gone.union(.write)) { [weak self] event in
            guard let self else { return }
            if event.isDisjoint(with: gone) { return onChange() }
            // Verschoben oder gelöscht: loslassen und neu nachsehen.
            source?.cancel()
            source = nil
            onStop()
            start()
        }
        // Erst jetzt der Anfangsstand: so entgeht nichts.
        if source != nil { onStart(folder.path) }
    }

    /// Ohne Takt: meldet sich, sobald sich darüber etwas tut.
    private func wait(for folder: URL) {
        let nearest = { () -> URL in
            var dir = folder.deletingLastPathComponent()
            while dir.path != "/", !Self.exists(dir) { dir = dir.deletingLastPathComponent() }
            return dir
        }
        let dir = nearest()
        let look = { [weak self] in
            guard let self, above != nil, Self.exists(folder) || nearest() != dir else { return }
            above?.cancel()
            above = nil
            start()
        }
        above = events(dir, [.write, .delete, .rename, .revoke]) { _ in look() }
        // Vielleicht ist er inzwischen schon wieder da.
        look()
    }
}
