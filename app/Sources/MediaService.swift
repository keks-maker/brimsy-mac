import AppKit

/// Was spielt: über den Adapter (`/usr/bin/perl` darf MediaRemote benutzen),
/// sonst über die Meldungen von Musik und Spotify. Nur Ereignisse, kein Abfragen.
final class MediaService {
    var onSession: ([String: Any]?) -> Void = { _ in }
    var onArtwork: (String, Data) -> Void = { _, _ in }
    /// Alle Player, für die Wahl in der Brücke: `{elected, players}`.
    var onPlayers: ([String: Any]) -> Void = { _ in }
    /// Ob Brimsy Musik und Spotify per AppleScript steuern darf (Schalter).
    var appleScript = false

    private var process: Process?
    private var state = MediaState()
    private var others = PlayerStates()
    /// Ob das gezielte Steuern scheitert; dann wie mit nur einem Player.
    private var targetFailures = 0
    private let targets = DispatchQueue(label: "de.keks.brimsy.media.target", qos: .userInitiated)
    /// Liegt diese Datei, wurde die Wahl des Systems nicht sicher freigegeben.
    private let marker = MacPrefs.directory.appendingPathComponent("media-override")
    private var buffer = Data()
    private var failures = 0
    private var running = false
    private var observers: [NSObjectProtocol] = []
    private var fallbackApp: String?

    private var framework: String? {
        Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework").path
    }
    private var script: String? { Bundle.main.path(forResource: "mediaremote-adapter", ofType: "pl") }

    func start() {
        guard !running else { return }
        running = true
        failures = 0
        targetFailures = 0
        try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let release = releaser() { targets.async(execute: release) }
        launch()
    }

    func stop() {
        guard running else { return }
        running = false
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
        state = MediaState()
        others = PlayerStates()
        onPlayers(["players": [Any]()])
        onSession(nil)
    }

    private var several: Bool { others.several && targetFailures < 2 }

    private func perl(_ args: [String]) -> Process? {
        guard let framework, let script, FileManager.default.fileExists(atPath: framework) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, framework] + args
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        p.environment = ProcessInfo.processInfo.environment.merging(["MEDIAREMOTEADAPTER_MARKER": marker.path]) { _, b in b }
        return p
    }

    private func launch() {
        guard let p = perl(["stream", "--micros", "--debounce=150", "--players"]) else { return fallback() }
        let pipe = Pipe()
        p.standardOutput = pipe
        buffer = Data()
        others = PlayerStates()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                self.adapterEnded()
                self.failures += 1
                if self.failures > 3 { return self.fallback() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.running { self.launch() } }
            }
        }
        do { try p.run(); process = p } catch { fallback() }
    }

    /// Ohne den Adapter stimmt die Liste der Player nicht mehr: die Brücke darf
    /// weder den Knopf noch einen davon weiter zeigen.
    func adapterEnded() {
        let before = several
        others = PlayerStates()
        state = MediaState()
        guard before else { return }
        onPlayers(["elected": 0, "players": [Any]()])
        onSession(nil)
    }

    /// Löst einen Rest von `target`, wenn einer da sein kann; läuft in `targets`.
    private func releaser() -> (() -> Void)? {
        guard let p = perl(["release"]) else { return nil }
        let marker = marker.path
        return {
            guard FileManager.default.fileExists(atPath: marker), (try? p.run()) != nil else { return }
            p.waitUntilExit()
        }
    }

    private func receive(_ data: Data) {
        guard running else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<end)
            buffer.removeSubrange(buffer.startIndex...end)
            take(line: line)
        }
    }

    /// Eine Zeile des Adapters verarbeiten.
    func take(line: Data) {
        let before = several
        if others.apply(line: line) {
            // Mit nur einem hat die Brücke nichts zu wählen.
            if before || several { tellPlayers() }
            // Wieder nur einer: zurück zu dem, was das System meldet.
            if before && !several { tellSession(artwork: true) }
        } else if state.apply(line: line), !several {
            tellSession(artwork: MediaState.carriesArtwork(line))
        }
    }

    private func tellSession(artwork: Bool) {
        let session = state.session(appName: appName(state.bundleID))
        onSession(session)
        if session != nil, artwork, let art = state.artwork {
            onArtwork(state.trackKey, art)
        }
    }

    private func tellPlayers() {
        let list: [[String: Any]] = !several ? [] : others.pids.compactMap { pid in
            guard let one = others.players[pid],
                  let session = one.state.session(appName: appName(one.state.bundleID)) else { return nil }
            return ["pid": pid, "new_art": one.newArt, "session": session]
        }
        onPlayers(["elected": others.elected, "players": list])
    }

    /// Das Cover eines Players noch einmal, wenn die Brücke zu ihm wechselt.
    func resendArtwork(pid: Int) {
        if let one = others.players[pid], let art = one.artwork { onArtwork(one.state.trackKey, art) }
    }

    private func appName(_ id: String?) -> String {
        guard let id, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id ?? "" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Rückfall ohne Adapter

    private static let players = [("com.apple.Music", "Music", "com.apple.Music.playerInfo"),
                                  ("com.spotify.client", "Spotify", "com.spotify.client.PlaybackStateChanged")]

    func fallback() {
        process = nil
        adapterEnded()
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        for (id, name, note) in Self.players {
            observers.append(center.addObserver(forName: Notification.Name(note), object: nil, queue: .main) { [weak self] n in
                self?.playerInfo(id, name, n.userInfo ?? [:])
            })
        }
    }

    private func playerInfo(_ id: String, _ name: String, _ info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            if fallbackApp == id { onSession(nil) }
            return
        }
        fallbackApp = id
        let ms = (info["Total Time"] as? NSNumber) ?? (info["Duration"] as? NSNumber)
        onSession(["app_id": id, "app_name": name, "title": info["Name"] as? String ?? "",
                   "artist": info["Artist"] as? String ?? "", "album": info["Album"] as? String ?? "",
                   "duration": (ms?.doubleValue ?? 0) / 1000,
                   "position": (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0,
                   "playing": state == "Playing", "can_seek": appleScript])
    }

    // MARK: Steuern

    /// Die Werte für `target` des Adapters; `nil` für Unbekanntes.
    static func targetArguments(_ cmd: String, seconds: Double, pid: Int) -> [String]? {
        let what: [String]
        switch cmd {
        case "playpause": what = ["send", "2"]
        case "next": what = ["send", "4"]
        case "prev": what = ["send", "5"]
        case "seek": what = ["seek", String(Int64(seconds * 1_000_000))]
        default: return nil
        }
        return ["target", String(pid)] + what
    }

    /// Ein Befehl an einen bestimmten Player, einer nach dem anderen: zwei
    /// zugleich würden sich die Wahl des Systems wegnehmen.
    private func send(to pid: Int, _ cmd: String, seconds: Double) {
        guard let args = Self.targetArguments(cmd, seconds: seconds, pid: pid), let p = perl(args) else { return }
        let release = releaser()
        targets.async { [weak self] in
            guard (try? p.run()) != nil else { return }
            p.waitUntilExit()
            let failed = p.terminationStatus != 0
            // Der Helfer kann zwischen Setzen und Freigeben geendet haben.
            release?()
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                let before = self.several
                self.targetFailures = failed ? self.targetFailures + 1 : 0
                if before && !self.several {
                    self.onPlayers(["players": [Any]()])
                    self.tellSession(artwork: true)
                }
            }
        }
    }

    func send(_ cmd: String, seconds: Double, pid: Int? = nil) {
        if process != nil, several, let pid {
            send(to: pid, cmd, seconds: seconds)
        } else if process != nil {
            let args: [String]
            switch cmd {
            case "playpause": args = ["send", "2"]
            case "next": args = ["send", "4"]
            case "prev": args = ["send", "5"]
            case "seek": args = ["seek", String(Int64(seconds * 1_000_000))]
            default: return
            }
            try? perl(args)?.run()
        } else if appleScript, let id = fallbackApp {
            let verb: String
            switch cmd {
            case "playpause": verb = "playpause"
            case "next": verb = "next track"
            case "prev": verb = "previous track"
            case "seek": verb = "set player position to \(seconds)"
            default: return
            }
            var error: NSDictionary?
            NSAppleScript(source: "tell application id \"\(id)\" to \(verb)")?.executeAndReturnError(&error)
        }
    }
}
