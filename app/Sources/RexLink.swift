import Foundation

/// Eine WebSocket-Verbindung über den Unix-Socket des Rex-Servers. Liest auf
/// einem eigenen Faden; ohne Daten kostet sie nichts.
final class RexSocket {
    private var fd: Int32 = -1
    private let writing = NSLock()
    private var buffer = Data()

    init?(path: String, url: String, proto: String) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8.prefix($0.count - 1))) }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) }
        }
        var uid: uid_t = 0, gid: gid_t = 0
        // Nur ein Server desselben Benutzers.
        guard connected == 0, getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        guard write(Data("GET \(url) HTTP/1.1\r\nHost: rex\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Protocol: \(proto)\r\n\r\n".utf8)) else { return nil }
        let end = Data("\r\n\r\n".utf8)
        while buffer.range(of: end) == nil {
            guard buffer.count < 16384, fill() else { return nil }
        }
        let head = buffer.range(of: end)!
        guard buffer.prefix(12) == Data("HTTP/1.1 101".utf8) else { return nil }
        buffer = Data(buffer[head.upperBound...])
        // Ab jetzt wartet das Lesen beliebig lange.
        limit = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    /// Höchstens so lange wartet ein Lesen.
    func patience(_ seconds: Double) {
        var limit = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1e6))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Weckt das wartende Lesen; geschlossen wird mit dem letzten Verweis.
    func shut() { shutdown(fd, SHUT_RDWR) }

    private func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + at, raw.count - at)
                if n <= 0 { return false }
                at += n
            }
            return true
        }
    }

    private func fill() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &chunk, chunk.count)
        if n <= 0 { return false }
        buffer.append(contentsOf: chunk[0..<n])
        return true
    }

    @discardableResult
    func send(_ payload: Data, opcode: UInt8 = 1) -> Bool {
        writing.lock()
        defer { writing.unlock() }
        return write(RexWire.frame(payload, opcode: opcode, mask: (0..<4).map { _ in UInt8.random(in: 0...255) }))
    }

    /// Die nächste ganze Nachricht; `nil`: die Verbindung ist zu.
    func next() -> Data? {
        var message = Data()
        while true {
            guard let f = RexWire.parse(&buffer) else {
                guard fill() else { return nil }
                continue
            }
            switch f.opcode {
            case 8: return nil
            case 9: send(f.payload, opcode: 10)
            case 10: continue
            default:
                message.append(f.payload)
                if f.fin { return message }
            }
        }
    }
}

/// Warum keine Eingabe möglich ist.
enum RexLock: Equatable {
    /// Sitzung, Programm oder Block gibt es nicht mehr.
    case ended
    /// Die Verbindung ist weg.
    case lost
    case noServer
    /// Der Helfer läuft nicht in diesem Block (tmux, fremde Umgebung …).
    case elsewhere
}

/// Was an die Oberfläche geht, in dieser Reihenfolge.
enum RexUpdate: Equatable {
    /// Alles neu: Größe und Inhalt samt Vorgeschichte.
    case screen(cols: Int, rows: Int, content: Data)
    case output(Data)
    case locked(RexLock)
    case live
    /// Ein anderer Client (Rex am Mac, iPhone) bestimmt die Größe, oder wieder wir.
    case foreign(Bool)
    /// Rex hat dem Block Grundfarben gegeben (beim Verbinden und bei jedem Wechsel).
    case theme(RexTheme)
}

/// Die Verbindung zu einem Block: mitlesen und Ereignisse schicken. Alles
/// läuft auf einem eigenen Faden, die Rückmeldungen auf `deliverOn`.
final class RexLink {
    /// So viel Ausgabe darf warten; mehr wird verworfen und neu geholt.
    static let backlog = 2 << 20
    private static let full = 1_500_000, tailBytes = 400_000

    var onUpdates: ([RexUpdate]) -> Void = { _ in }
    /// Welches Raster wir brauchen, nach der Zelle von Rex in Pixeln (`nil`:
    /// unbekannt); läuft auf `deliverOn`. Ohne: die Größe bleibt unberührt.
    var plan: ((CGSize?) -> (cols: Int, rows: Int))?
    /// Das Programm, das bei einem Absturz die alte Größe zurücksetzt.
    var guardExecutable: URL?

    private let block: String, path: String, pids: [Int32]
    private let queue = DispatchQueue(label: "de.keks.brimsy.rex")
    private let deliverOn: DispatchQueue
    private var control: RexSocket?
    private var data: RexSocket?
    private var session = ""
    private var callbacks: [String: ([String: Any]?) -> Void] = [:]
    private var serial = 0
    private var stream = RexWire.Stream()
    private var size = (cols: 0, rows: 0)
    private let server: String
    private var client = ""
    /// Die Größe vor der Übernahme; gesetzt, solange wir in der Reihe stehen.
    private var before: (cols: Int, rows: Int)?
    private var wanted = (cols: 0, rows: 0)
    /// Die zuletzt an Rex geschickte Größe.
    private var sent = (cols: 0, rows: 0)
    private var foreign = false
    private var theme: RexTheme?
    /// Gerade abgegeben und gleich wieder genommen: kein fremder Besitzer.
    private var handingOver = false
    private var appearanceCheck: DispatchWorkItem?
    /// Ein Wechsel des Macs, der vor dem ersten Bild kam.
    private var missedDark: Bool?
    private var shown = false
    private var sentry: RexGuard?

    private let gate = NSLock()
    private var shut: RexLock?
    private var pending: [RexUpdate] = []
    private var pendingBytes = 0
    private var scheduled = false

    // Abgleich: Der Schnappschuss (`format`) trägt keine Stelle im Datenstrom.
    // Was seit der Abfrage eintraf, wird deshalb aufgehoben und danach
    // eingespielt. Fiel dabei Ausgabe an, ist der Anschluss unsicher: dann wird
    // nach einer Ruhepause neu geholt, bei Dauerausgabe in wachsenden Abständen.
    private static let quiet = 0.25, settle = 0.15, patienceMax = 8.0
    private var loading = false
    private var held = Data()
    /// Während des Holens kam Ausgabe oder eine neue Größe.
    private var noisy = false
    private var lastOutput = 0.0, cleanUntil = 0.0
    /// Seit wann das Bild nicht sicher stimmt; `nil`: es stimmt.
    private var unsureSince: Double?
    private var patience = 1.0
    private var check: DispatchWorkItem?
    /// Schon abgegeben.
    private var gone = false

    init(server: String, block: String, pids: [Int32], deliverOn: DispatchQueue = .main) {
        self.block = block
        self.pids = pids
        self.server = server
        self.path = RexWire.socketPath(server) ?? ""
        self.deliverOn = deliverOn
    }

    /// Gesperrt: nichts geht mehr an den Block.
    var lockReason: RexLock? {
        gate.lock()
        defer { gate.unlock() }
        return shut
    }

    func start() { queue.async { self.open() } }

    private func open() {
        guard lockReason == nil else { return }
        guard !path.isEmpty, let c = RexSocket(path: path, url: "/api/control", proto: "rex.control.v1") else {
            return lock(.noServer)
        }
        control = c
        Self.hello(c)
        read(c) { [weak self] m in self?.controlMessage(m) }
        call("target.resolve", ["kinds": ["block"], "queries": [block]]) { [weak self] r in
            guard let self else { return }
            let first = (r?["results"] as? [[String: Any]])?.first
            guard let id = (first?["target"] as? [String: Any])?["session_id"] as? String else { return lock(.ended) }
            session = id
            call("session.attach", ["session_id": id]) { [weak self] r in
                guard let self, let r else { self?.lock(.ended); return }
                client = r["client_id"] as? String ?? ""
                checkProcess()
            }
        }
    }

    /// Nur wenn das Programm der Sitzung wirklich in diesem Block läuft.
    private func checkProcess() {
        method("process", [:]) { [weak self] r in
            guard let self else { return }
            guard let r, RexWire.runs(pids, in: r) else { return lock(.elsewhere) }
            if plan == nil { connectData() } else { measure() }
        }
    }

    // MARK: Größe

    /// Vor der Übernahme: die jetzige Größe und die Zelle, die der Besitzer
    /// meldet. Gezählt wird sie nur von einem Mac.
    private func measure() {
        method("size", [:]) { [weak self] r in
            guard let self else { return }
            guard let r, let cols = r["columns"] as? Int, let rows = r["rows"] as? Int else { return connectData() }
            var cell: CGSize?
            if let w = r["cell_width_px"] as? Int, let h = r["cell_height_px"] as? Int, w > 0, h > 0 {
                cell = CGSize(width: Double(w), height: Double(h))
            }
            let go = { [weak self] (cell: CGSize?) in
                guard let self else { return }
                deliverOn.async { [weak self] in
                    guard let grid = self?.plan?(cell) else { return }
                    self?.queue.async { self?.take(grid, old: (cols, rows)) }
                }
            }
            guard let owner = r["owner"] as? String else { return go(cell) }
            call("client.list", [:]) { r in
                let found = (r?["clients"] as? [[String: Any]])?.first { $0["client_id"] as? String == owner }
                let platform = (found?["info"] as? [String: Any])?["platform"] as? String
                go(platform == "macos" ? cell : nil)
            }
        }
    }

    private func take(_ grid: (cols: Int, rows: Int), old: (cols: Int, rows: Int)) {
        guard lockReason == nil else { return }
        before = old
        wanted = grid
        sent = grid
        sentry = guardExecutable.flatMap { RexGuard(executable: $0, server: server, block: block, old: old, ours: grid) }
        own { [weak self] in
            // Schon wieder geschlossen: nach der Abgabe nichts mehr ändern.
            guard self?.lockReason == nil else { return }
            self?.method("resize", ["columns": grid.cols, "rows": grid.rows]) { [weak self] _ in
                // Das Programm zeichnet sich neu; kurz danach erst das Bild holen.
                self?.queue.asyncAfter(deadline: .now() + Self.settle) { self?.connectData() }
            }
        }
    }

    private func own(_ done: @escaping () -> Void) {
        call("session.own_block", ["session_id": session, "block_ids": [block], "mode": "take"]) { _ in done() }
    }

    /// Nach einer fremden Übernahme: ein Klick holt die Größe zurück.
    func reclaim() {
        queue.async { [self] in
            guard lockReason == nil, foreign, before != nil else { return }
            own {}
        }
    }

    /// So viel Zeit hat Rex, um dem Block nach einem Wechsel des Macs seine
    /// neuen Farben zu schicken.
    static let appearanceWait = 1.0

    /// Der Mac hat hell oder dunkel gewechselt. Solange uns der Block gehört,
    /// hält Rex' Server die neuen Farben von Rex zurück, bis Rex wieder
    /// Besitzer ist. Also einmal abgeben (der Besitz fällt an Rex) und gleich
    /// wieder nehmen; die Farben bleiben, unsere Größe kommt zurück.
    func recolor(dark: Bool) {
        queue.async { [self] in
            appearanceCheck?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, lockReason == nil else { return }
                // Noch beim Verbinden: nach dem ersten Bild nachholen.
                guard size.cols > 0, !loading || shown else { return missedDark = dark }
                // Palette neu holen: auch ein Programm kann sie geändert haben.
                repaint()
                guard !foreign, before != nil, !handingOver, let was = theme?.dark, was != dark else { return }
                handingOver = true
                call("session.disown_block", ["session_id": session, "block_ids": [block]]) { [weak self] r in
                    let previous = (r?["blocks"] as? [[String: Any]])?.first?["owner"] as? String
                    self?.takeBack(previous)
                }
            }
            appearanceCheck = work
            queue.asyncAfter(deadline: .now() + Self.appearanceWait, execute: work)
        }
    }

    /// Nach dem kurzen Abgeben wieder nehmen, außer inzwischen hat ein
    /// anderer Client den Block übernommen.
    private func takeBack(_ previous: String?) {
        guard lockReason == nil else { return }
        method("size", [:]) { [weak self] r in
            guard let self, lockReason == nil else { return }
            if let owner = r?["owner"] as? String, owner != previous, owner != client {
                handingOver = false
                foreign = true
                push(.foreign(true))
                return
            }
            own { [weak self] in
                guard let self else { return }
                handingOver = false
                guard lockReason == nil else { return }
                method("resize", ["columns": sent.cols, "rows": sent.rows]) { _ in }
            }
        }
    }

    /// Das Bild neu holen, auch wenn gerade eines unterwegs ist.
    private func repaint() {
        if loading { noisy = true } else { unsure() }
    }

    /// Anderer Monitor oder andere Schrift: ein anderes Raster. Bestimmt ein
    /// anderer Client die Größe, wird nur gemerkt.
    func want(cols: Int, rows: Int) {
        queue.async { [self] in
            guard lockReason == nil, before != nil else { return }
            wanted = (cols, rows)
            sendSize()
        }
    }

    /// Nur solange der Block uns gehört.
    private func sendSize() {
        guard lockReason == nil, !foreign, let before, wanted != sent else { return }
        sent = wanted
        sentry?.dismiss()
        sentry = guardExecutable.flatMap { RexGuard(executable: $0, server: server, block: block, old: before, ours: wanted) }
        method("resize", ["columns": wanted.cols, "rows": wanted.rows]) { _ in }
    }

    /// Den Besitz abgeben, dann abmelden und schließen. Rex gibt dem früheren
    /// Besitzer seine Größe selbst; gibt es keinen, setzen wir die alte.
    private func release() {
        check?.cancel()
        check = nil
        appearanceCheck?.cancel()
        appearanceCheck = nil
        // Läuft schon (erst gesperrt, dann geschlossen): nicht dazwischenfahren.
        guard !gone else { return }
        let bye = Data([0x03, 0xe8])
        data?.send(bye, opcode: 8)
        data?.shut()
        let control = control
        var done = false
        let finish = { [self] in
            guard !done else { return }
            done = true
            control?.send(bye, opcode: 8)
            control?.shut()
            callbacks = [:]
            // Nicht abgemeldet: der Wächter merkt es jetzt.
            sentry = nil
        }
        gone = control != nil
        guard control != nil, !session.isEmpty else { return finish() }
        let detach = { [self] in _ = call("session.detach", ["session_id": session]) { _ in finish() } }
        if let old = before {
            before = nil
            call("session.disown_block", ["session_id": session, "block_ids": [block]]) { [self] r in
                let owner = (r?["blocks"] as? [[String: Any]])?.first?["owner"] as? String
                let restored = { [self] in
                    if r != nil {
                        sentry?.dismiss()
                        sentry = nil
                    }
                    detach()
                }
                guard r != nil, owner == nil else { return restored() }
                method("resize", ["columns": old.cols, "rows": old.rows]) { _ in restored() }
            }
        } else {
            detach()
        }
        // Antwortet Rex nicht: trotzdem zu (der Wächter bleibt dann zuständig).
        queue.asyncAfter(deadline: .now() + 1, execute: finish)
    }

    /// Fragen und Antworten über eine eigene kurze Verbindung, ohne Faden und
    /// ohne Ansicht. `limit`: so lange darf alles zusammen dauern.
    private static func brief(_ server: String, limit: Double? = nil)
        -> (socket: RexSocket, ask: (String, [String: Any]) -> [String: Any]?)? {
        guard let path = RexWire.socketPath(server),
              let c = RexSocket(path: path, url: "/api/control", proto: "rex.control.v1") else { return nil }
        let end = limit.map { clock + $0 }
        if let limit { c.patience(limit) }
        hello(c)
        var serial = 0
        return (c, { method, payload in
            serial += 1
            let id = "g\(serial)"
            let m: [String: Any] = ["type": "request", "id": id, "method": method, "payload": payload]
            guard let body = try? JSONSerialization.data(withJSONObject: m), c.send(body) else { return nil }
            while end.map({ clock < $0 }) ?? true, let answer = c.next() {
                guard let a = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any], a["id"] as? String == id else { continue }
                return a["error"] == nil ? (a["payload"] as? [String: Any] ?? [:]) : nil
            }
            return nil
        })
    }

    private static func session(of block: String, _ ask: (String, [String: Any]) -> [String: Any]?) -> String? {
        let found = ask("target.resolve", ["kinds": ["block"], "queries": [block]])
        let target = (found?["results"] as? [[String: Any]])?.first?["target"] as? [String: Any]
        return target?["session_id"] as? String
    }

    /// „In Rex öffnen“: Sitzung in der App wählen und den Block fokussieren.
    /// Über eine neue Verbindung, denn nach Sperre oder Sitzungsende ist die
    /// alte zu. `done` kommt immer und genau einmal: auch wenn es den Block
    /// nicht mehr gibt oder Rex nicht antwortet.
    /// Kam nach `click` ein neuerer Klick, ändert dieser Aufruf nichts mehr.
    static func showInApp(server: String, block: String, limit: Double = 3, click: Int = AgentWindow.clicks.next(),
                          deliverOn: DispatchQueue = .main, _ done: @escaping () -> Void) {
        var waiting = true
        let finish = {
            guard waiting else { return }
            waiting = false
            done()
        }
        deliverOn.asyncAfter(deadline: .now() + limit, execute: finish)
        DispatchQueue.global(qos: .userInitiated).async {
            focus(server: server, block: block, limit: limit) { AgentWindow.clicks.isNewest(click) }
            deliverOn.async(execute: finish)
        }
    }

    private static func focus(server: String, block: String, limit: Double, wanted: () -> Bool) {
        guard let (c, ask) = brief(server, limit: limit), let session = session(of: block, ask),
              wanted(), ask("session.attach", ["session_id": session]) != nil else { return }
        let apps = ask("client.list", ["kinds": ["app"]])?["clients"] as? [[String: Any]] ?? []
        // Die App auf diesem Mac, am besten die, die die Sitzung zeigt.
        let local = apps.filter { ($0["principal"] as? [String: Any])?["kind"] as? String == "peer" }
        let chosen = local.first { ($0["session_ids"] as? [String] ?? []).contains(session) } ?? local.first
        if let client = chosen?["client_id"] as? String, wanted() {
            _ = ask("client.perform", ["client_id": client, "action": "session.select",
                                       "args": ["session_id": session], "timeout_ms": 2000])
        }
        if wanted() { _ = ask("session.focus_block", ["session_id": session, "block_id": block]) }
        _ = ask("session.detach", ["session_id": session])
        c.send(Data([0x03, 0xe8]), opcode: 8)
    }

    /// Für den Wächter: die alte Größe setzen, wenn der Block niemandem gehört
    /// und noch unsere Größe hat.
    static func restore(server: String, block: String, old: (cols: Int, rows: Int), ours: (cols: Int, rows: Int)) {
        guard let (c, ask) = brief(server), let session = session(of: block, ask),
              ask("session.attach", ["session_id": session]) != nil else { return }
        let call = { (name: String, args: [String: Any]) in
            ask("block.method", ["session_id": session, "block_id": block, "method": name, "args": args])
        }
        // Rex braucht einen Augenblick, bis die alte Verbindung weg ist.
        for _ in 0..<20 {
            guard let size = call("size", [:]) else { return }
            if size["owner"] as? String == nil {
                if size["columns"] as? Int == ours.cols, size["rows"] as? Int == ours.rows {
                    _ = call("resize", ["columns": old.cols, "rows": old.rows])
                }
                break
            }
            usleep(100_000)
        }
        _ = ask("session.detach", ["session_id": session])
        c.send(Data([0x03, 0xe8]), opcode: 8)
    }

    private static func hello(_ c: RexSocket) {
        let hello: [String: Any] = ["type": "hello", "api_revision": 31,
                                    "client": ["kind": "other", "platform": "macos", "name": "brimsy", "version": "1"]]
        c.send((try? JSONSerialization.data(withJSONObject: hello)) ?? Data())
    }

    private func connectData() {
        call("data.connect", ["session_id": session, "block_id": block, "data_ref_id": "terminal",
                              "subprotocol": "rex.data.terminal.v1"]) { [weak self] r in
            guard let self, var ticket = r?["ticket"] as? String else { self?.lock(.ended); return }
            ticket = ticket.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while ticket.count % 4 != 0 { ticket += "=" }
            guard let bytes = Data(base64Encoded: ticket),
                  let d = RexSocket(path: path, url: "/api/data", proto: "rex.data.terminal.v1") else { return lock(.lost) }
            data = d
            d.send(Data([1]) + bytes, opcode: 2)
            read(d) { [weak self] m in self?.dataMessage(m) }
        }
    }

    private func read(_ socket: RexSocket, _ handle: @escaping (Data) -> Void) {
        let queue = queue
        Thread.detachNewThread { [weak self] in
            while let message = socket.next() {
                // Der Leser wartet, bis verarbeitet ist: so staut sich nichts.
                queue.sync { handle(message) }
            }
            queue.async { self?.lock(.lost) }
        }
    }

    private func call(_ method: String, _ payload: [String: Any], _ done: @escaping ([String: Any]?) -> Void) {
        serial += 1
        let id = "b\(serial)"
        callbacks[id] = done
        let m: [String: Any] = ["type": "request", "id": id, "method": method, "payload": payload]
        guard let body = try? JSONSerialization.data(withJSONObject: m), control?.send(body) == true else {
            callbacks[id] = nil
            return lock(.lost)
        }
    }

    private func method(_ name: String, _ args: [String: Any], _ done: @escaping ([String: Any]?) -> Void) {
        call("block.method", ["session_id": session, "block_id": block, "method": name, "args": args], done)
    }

    private func controlMessage(_ data: Data) {
        guard let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let id = m["id"] as? String, let done = callbacks.removeValue(forKey: id) {
            done(m["error"] == nil ? (m["payload"] as? [String: Any] ?? [:]) : nil)
        } else if let outer = m["payload"] as? [String: Any], let inner = outer["payload"] as? [String: Any],
                  let event = inner["event"] as? [String: Any] {
            let about = event["payload"] as? [String: Any]
            guard about?["block_id"] as? String == block else { return }
            let kind = event["type"] as? String
            if kind == "block_owner_changed", handingOver { return }
            if kind == "block_owner_changed", before != nil {
                let owner = about?["owner"] as? String
                let other = owner != nil && owner != client
                if other != foreign {
                    foreign = other
                    push(.foreign(other))
                    sendSize()
                }
                return
            }
            if kind == "block_closed" || (kind == "block_event" && about?["name"] as? String == "child_exited") {
                lock(.ended)
            }
        }
    }

    private static var clock: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    private func dataMessage(_ message: Data) {
        for item in stream.feed(message) {
            switch item {
            case .output(let bytes):
                output(bytes)
            case .control(let c):
                if c["type"] as? String == "resize", let cols = c["cols"] as? Int, let rows = c["rows"] as? Int {
                    let first = size.cols == 0
                    size = (cols, rows)
                    if first {
                        load()
                    } else if loading {
                        noisy = true
                    } else {
                        patience = 1
                        unsure()
                    }
                } else if c["type"] as? String == "theme" {
                    let next = RexTheme(message: c)
                    guard next != theme else { continue }
                    theme = next
                    push(.theme(next))
                    // Das Abbild bringt die ganze Palette neu.
                    if size.cols > 0 { repaint() }
                } else if c["type"] as? String == "child_exited" {
                    lock(.ended)
                }
            }
        }
    }

    private func output(_ bytes: Data) {
        let now = Self.clock
        lastOutput = now
        // Vor der ersten Größe steckt alles im ersten Schnappschuss.
        guard size.cols > 0 else { return }
        if loading {
            noisy = true
            held.append(bytes)
            // Zu viel: das Ende genügt, abgeglichen wird ohnehin.
            if held.count > Self.backlog { held = Data(held.suffix(Self.backlog / 2)) }
        } else {
            if now < cleanUntil || unsureSince != nil { unsure() }
            push(.output(bytes))
        }
    }

    /// Das Bild kann abweichen: später neu holen.
    private func unsure() {
        if unsureSince == nil { unsureSince = Self.clock }
        schedule()
    }

    private func schedule() {
        guard check == nil, !loading, let since = unsureSince, lockReason == nil else { return }
        let due = min(lastOutput + Self.quiet, since + patience)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            check = nil
            guard !loading, let since = unsureSince, lockReason == nil else { return }
            let now = Self.clock
            if now >= lastOutput + Self.quiet - 0.005 {
                load()
            } else if now >= since + patience - 0.005 {
                patience = min(patience * 2, Self.patienceMax)
                load()
            } else {
                schedule()
            }
        }
        check = work
        queue.asyncAfter(deadline: .now() + max(due - Self.clock, 0.01), execute: work)
    }

    /// Bildschirm und Vorgeschichte als Steuerfolgen holen.
    private func load() {
        loading = true
        held = Data()
        noisy = Self.clock - lastOutput < Self.settle
        check?.cancel()
        check = nil
        let args: [String: Any] = ["format": "vt", "extra_cursor": true, "extra_modes": true, "extra_style": true,
                                   "extra_palette": true, "extra_scrolling_region": true, "max_bytes": 900_000]
        method("format", args) { [weak self] r in
            guard let self else { return }
            guard let r, let text = r["content"] as? String else { return lock(.ended) }
            let head = Data(text.utf8)
            guard let id = r["id"] as? Int, let total = r["total"] as? Int else { return loaded(head) }
            if total <= Self.full {
                blob(id, from: head.count, into: head) { [weak self] all in self?.loaded(all) }
            } else {
                blob(id, from: total - Self.tailBytes, into: Data()) { [weak self] tail in
                    self?.loaded(RexWire.join(head: head, tail: tail))
                }
            }
        }
    }

    private func blob(_ id: Int, from: Int, into: Data, shift: Int = 0, _ done: @escaping (Data) -> Void) {
        method("blob_read", ["id": id, "offset": from + shift, "max_bytes": 900_000]) { [weak self] r in
            guard let self else { return }
            guard let text = r?["data"] as? String else {
                // Mitten in einem Zeichen angesetzt: ein Byte weiter.
                return shift < 3 ? blob(id, from: from, into: into, shift: shift + 1, done) : done(into)
            }
            let part = Data(text.utf8)
            if r?["eof"] as? Bool == true || part.isEmpty { return done(into + part) }
            blob(id, from: from + shift + part.count, into: into + part, done)
        }
    }

    private func loaded(_ content: Data) {
        loading = false
        push(.screen(cols: size.cols, rows: size.rows, content: content))
        if !held.isEmpty { push(.output(held)) }
        held = Data()
        push(.live)
        shown = true
        if let dark = missedDark {
            missedDark = nil
            recolor(dark: dark)
        }
        cleanUntil = Self.clock + Self.settle
        if noisy {
            unsureSince = Self.clock
            schedule()
        } else {
            unsureSince = nil
            patience = 1
        }
    }

    /// Die Oberfläche kam nicht nach.
    private func push(_ update: RexUpdate) {
        gate.lock()
        if case .output(let bytes) = update {
            pendingBytes += bytes.count
            if pendingBytes > Self.backlog {
                pending.removeAll { if case .output = $0 { return true } else { return false } }
                pendingBytes = 0
                gate.unlock()
                // Verworfenes holt der Abgleich nach; `push` läuft auf `queue`.
                return unsure()
            }
            if case .output(let before)? = pending.last, before.count < 1 << 17 {
                pending[pending.count - 1] = .output(before + bytes)
                gate.unlock()
                return
            }
        }
        pending.append(update)
        let start = !scheduled
        scheduled = true
        gate.unlock()
        if start { deliverOn.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        gate.lock()
        // Höchstens 256 KB je Durchgang, damit die Oberfläche bedienbar bleibt.
        var batch: [RexUpdate] = [], bytes = 0
        while !pending.isEmpty, bytes < 1 << 18 {
            let u = pending.removeFirst()
            if case .output(let d) = u {
                bytes += d.count
                pendingBytes = max(pendingBytes - d.count, 0)
            }
            batch.append(u)
        }
        let more = !pending.isEmpty
        scheduled = more
        gate.unlock()
        onUpdates(batch)
        if more { deliverOn.async { [weak self] in self?.drain() } }
    }

    /// Sofort und endgültig. Der Besitz geht gleich zurück.
    func lock(_ why: RexLock) {
        gate.lock()
        let first = shut == nil
        if first { shut = why }
        gate.unlock()
        guard first else { return }
        push(.locked(why))
        queue.async { [self] in release() }
    }

    /// Ein Ereignis (`key`, `paste`, `wheel`, `mouse`) an den Block. Gesperrt
    /// geht nichts; ein Fehler sperrt.
    func send(_ type: String, _ payload: [String: Any]) {
        guard lockReason == nil else { return }
        queue.async { [self] in
            guard lockReason == nil, !session.isEmpty, data != nil else { return }
            call("block.event", ["session_id": session, "block_id": block, "event": ["type": type, "payload": payload]]) { [weak self] r in
                if r == nil { self?.lock(.ended) }
            }
        }
    }

    /// Gibt den Besitz ab und meldet sich ab, damit Rex den Client nicht
    /// weiterführt.
    func close() {
        gate.lock()
        if shut == nil { shut = .lost }
        pending = []
        gate.unlock()
        onUpdates = { _ in }
        plan = nil
        queue.async { [self] in release() }
    }
}
