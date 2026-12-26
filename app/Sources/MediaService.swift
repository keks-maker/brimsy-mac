import AppKit

/// Was spielt: über den Adapter (`/usr/bin/perl` darf MediaRemote benutzen),
/// sonst über die Meldungen von Musik und Spotify. Nur Ereignisse, kein Abfragen.
final class MediaService {
    var onSession: ([String: Any]?) -> Void = { _ in }
    var onArtwork: (String, Data) -> Void = { _, _ in }
    /// Ob Brimsy Musik und Spotify per AppleScript steuern darf (Schalter).
    var appleScript = false

    private var process: Process?
    private var state = MediaState()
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
        onSession(nil)
    }

    private func perl(_ args: [String]) -> Process? {
        guard let framework, let script, FileManager.default.fileExists(atPath: framework) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, framework] + args
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        return p
    }

    private func launch() {
        guard let p = perl(["stream", "--micros", "--debounce=150"]) else { return fallback() }
        let pipe = Pipe()
        p.standardOutput = pipe
        buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                self.failures += 1
                if self.failures > 3 { return self.fallback() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.running { self.launch() } }
            }
        }
        do { try p.run(); process = p } catch { fallback() }
    }

    private func receive(_ data: Data) {
        guard running else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<end)
            buffer.removeSubrange(buffer.startIndex...end)
            guard state.apply(line: line) else { continue }
            let session = state.session(appName: appName(state.bundleID))
            onSession(session)
            if session != nil, MediaState.carriesArtwork(line), let art = state.artwork {
                onArtwork(state.trackKey, art)
            }
        }
    }

    private func appName(_ id: String?) -> String {
        guard let id, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id ?? "" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Rückfall ohne Adapter

    private static let players = [("com.apple.Music", "Music", "com.apple.Music.playerInfo"),
                                  ("com.spotify.client", "Spotify", "com.spotify.client.PlaybackStateChanged")]

    private func fallback() {
        process = nil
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

    func send(_ cmd: String, seconds: Double) {
        if process != nil {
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
