import Foundation

/// Was der Adapter meldet, zusammengeführt: `diff`-Meldungen ändern nur die
/// genannten Felder, `null` entfernt eines. Reine Rechnung.
struct MediaState {
    private(set) var payload: [String: Any] = [:]

    init(payload: [String: Any] = [:]) {
        self.payload = payload.filter { !($0.value is NSNull) }
    }

    /// Eine Zeile des Adapters. `false`: nichts Neues.
    mutating func apply(line: Data) -> Bool {
        guard let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              msg["type"] as? String == "data",
              let new = msg["payload"] as? [String: Any] else { return false }
        if msg["diff"] as? Bool != true {
            payload = [:]
        }
        for (k, v) in new {
            if v is NSNull { payload[k] = nil } else { payload[k] = v }
        }
        return true
    }

    /// Ob sich das Cover mit dieser Zeile geändert hat.
    static func carriesArtwork(_ line: Data) -> Bool {
        let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        return (msg?["payload"] as? [String: Any])?.keys.contains("artworkData") ?? false
    }

    var bundleID: String? {
        (payload["parentApplicationBundleIdentifier"] ?? payload["bundleIdentifier"]) as? String
    }

    var title: String { payload["title"] as? String ?? "" }
    var artist: String { payload["artist"] as? String ?? "" }
    /// Schlüssel des Liedes, wie die Brücke ihn bildet.
    var trackKey: String { "\(title.trimmingCharacters(in: .whitespacesAndNewlines))\u{1}\(artist.trimmingCharacters(in: .whitespacesAndNewlines))" }

    var artwork: Data? {
        (payload["artworkData"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
    }

    /// Die Sitzung für die Brücke; `nil`, wenn nichts läuft.
    func session(appName: String, now: Date = Date()) -> [String: Any]? {
        guard let id = bundleID, !payload.isEmpty else { return nil }
        let micros = { (k: String) -> Double? in (payload[k] as? NSNumber).map { $0.doubleValue / 1_000_000 } }
        let playing = payload["playing"] as? Bool ?? false
        let age = micros("timestampEpochMicros").map { max(0, now.timeIntervalSince1970 - $0) } ?? 0
        var out: [String: Any] = [
            "app_id": id, "app_name": appName, "title": title, "artist": artist,
            "album": payload["album"] as? String ?? "",
            "duration": micros("durationMicros") ?? 0,
            "position": micros("elapsedTimeMicros") ?? 0,
            "playing": playing, "age": playing ? age : 0,
        ]
        if let rate = payload["playbackRate"] as? NSNumber { out["rate"] = rate.doubleValue }
        if let prohibits = payload["prohibitsSkip"] as? Bool, prohibits {
            out["can_prev"] = false
            out["can_next"] = false
        }
        return out
    }
}

/// Alle Player einzeln (Zeilen `players` des Adapters). Reine Rechnung: welcher
/// gezeigt wird, entscheidet die Brücke.
struct PlayerStates {
    struct One {
        var state: MediaState
        var artwork: Data?
        var newArt: Bool
    }

    private(set) var players: [Int: One] = [:]
    private(set) var elected = 0

    var several: Bool { players.count > 1 }
    var pids: [Int] { players.keys.sorted() }

    /// Eine Zeile des Adapters. `false`: keine Liste der Player.
    mutating func apply(line: Data) -> Bool {
        guard let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              msg["type"] as? String == "players",
              let list = msg["players"] as? [[String: Any]] else { return false }
        elected = (msg["elected"] as? NSNumber)?.intValue ?? 0
        var next: [Int: One] = [:]
        for entry in list {
            guard let pid = (entry["processIdentifier"] as? NSNumber)?.intValue else { continue }
            let state = MediaState(payload: entry)
            let old = players[pid]
            // Angemeldet ohne Lied und still: kein Player. Wer einmal da war,
            // bleibt, bis er sich abmeldet (beim Liedwechsel fehlt der Titel kurz).
            guard old != nil || !state.title.isEmpty || entry["playing"] as? Bool == true else { continue }
            let new = state.artwork
            let kept = old?.state.trackKey == state.trackKey ? old?.artwork : nil
            next[pid] = One(state: state, artwork: new ?? kept, newArt: new != nil)
        }
        players = next
        return true
    }
}
