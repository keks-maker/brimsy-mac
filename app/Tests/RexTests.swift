import AppKit
import XCTest
import SwiftTerm

/// Ein Rex-Server im Kleinen: Handschlag, Antworten, Datenstrom.
private final class FakeRex {
    let path = "/tmp/brimsy-fake-\(UUID().uuidString.prefix(8)).sock"
    var server: String { "unix://" + path }
    private var listener: Int32
    private let lock = NSLock()
    private var control: Int32 = -1, data: Int32 = -1
    private var all: [Int32] = []
    var events: [[String: Any]] = []
    var connections = 0
    var processPID: Int32 = 4242
    var extraPID: Int32 = getpid()
    var refuseEvents = false
    var methods: [String] = []
    var closes = 0
    var formats = 0
    /// So lange braucht die Antwort auf `format`.
    var formatDelay = 0.0
    var screen: (Int) -> String = { _ in "hallo\r\n" }
    private let writing = NSLock()
    /// Die Aufrufe zur Größe, in ihrer Reihenfolge.
    var sizing: [String] = []
    var owner: String?
    /// Wer den Block nimmt, sobald wir ihn abgeben.
    var takenBy: String?
    /// Der Block ist weg.
    var noBlock = false
    /// Rex nimmt die Verbindung an, antwortet aber nicht.
    var mute = false
    var focused: [String] = []

    init() {
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        _ = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        listen(listener, 4)
        let l = listener
        Thread.detachNewThread { [weak self] in
            while true {
                let fd = accept(l, nil, nil)
                if fd < 0 { return }
                // Der Client darf schon weg sein.
                var one: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                self?.lock.lock()
                self?.connections += 1
                self?.all.append(fd)
                self?.lock.unlock()
                Thread.detachNewThread { self?.serve(fd) }
            }
        }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
        all.forEach { shutdown($0, SHUT_RDWR) }
        unlink(path)
    }

    private func write(_ fd: Int32, _ data: Data) {
        writing.lock()
        defer { writing.unlock() }
        _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    /// Unmaskiert, wie ein Server.
    private func message(_ fd: Int32, _ payload: Data, _ opcode: UInt8 = 2) {
        var out = Data([0x80 | opcode])
        if payload.count < 126 {
            out.append(UInt8(payload.count))
        } else {
            out.append(contentsOf: [126, UInt8(payload.count >> 8), UInt8(payload.count & 255)])
        }
        write(fd, out + payload)
    }

    private func json(_ fd: Int32, _ value: [String: Any]) {
        message(fd, (try? JSONSerialization.data(withJSONObject: value)) ?? Data(), 1)
    }

    static let nonce: UInt64 = 123_456_789
    static func marked(_ json: String) -> Data { Data("\u{1b}_rex1;\(nonce);\(json)\u{1b}\\".utf8) }

    private func serve(_ fd: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        func fill() -> Bool {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { return false }
            buffer.append(contentsOf: chunk[0..<n])
            return true
        }
        while buffer.range(of: Data("\r\n\r\n".utf8)) == nil { if !fill() { return } }
        let head = String(decoding: buffer, as: UTF8.self)
        buffer = Data(buffer[buffer.range(of: Data("\r\n\r\n".utf8))!.upperBound...])
        write(fd, Data("HTTP/1.1 101 Switching Protocols\r\n\r\n".utf8))
        let isData = head.hasPrefix("GET /api/data")
        lock.lock()
        if isData { data = fd } else { control = fd }
        lock.unlock()
        while true {
            guard let f = RexWire.parse(&buffer) else {
                if !fill() { return }
                continue
            }
            if f.opcode == 8 {
                lock.lock()
                closes += 1
                lock.unlock()
                continue
            }
            if isData {
                var welcome = Data([0x81]) + Data(count: 23)
                welcome.append(contentsOf: (0..<8).map { UInt8((Self.nonce >> (8 * $0)) & 255) })
                message(fd, welcome)
                message(fd, Data("GHOSTSNP".utf8) + Data([0, 1, 2]))
                message(fd, Self.marked(#"{"type":"resize","cols":40,"rows":8}"#))
                continue
            }
            guard let m = (try? JSONSerialization.jsonObject(with: f.payload)) as? [String: Any],
                  let id = m["id"] as? String, let method = m["method"] as? String else { continue }
            let p = m["payload"] as? [String: Any] ?? [:]
            var out: [String: Any] = [:]
            var failed = false
            var delay = 0.0
            lock.lock()
            methods.append(method)
            lock.unlock()
            if mute { continue }
            switch method {
            case "target.resolve": out = ["results": noBlock ? [] : [["target": ["session_id": "session:1"]]]]
            case "session.focus_block":
                lock.lock()
                focused.append(p["block_id"] as? String ?? "")
                lock.unlock()
            case "data.connect": out = ["ticket": "AAECAwQFBgcICQoLDA0ODw"]
            case "session.attach": out = ["client_id": "client:wir"]
            case "session.own_block": sizing.append("own \(p["mode"] as? String ?? "")")
            case "session.disown_block":
                sizing.append("disown")
                out = ["blocks": [owner.map { ["block_id": "block:1", "owner": $0] } ?? ["block_id": "block:1"]]]
                if let takenBy { owner = takenBy }
            case "client.list":
                out = ["clients": [["client_id": "client:mac", "info": ["platform": "macos"]],
                                   ["client_id": "client:iphone", "info": ["platform": "ios"]]]]
            case "block.method":
                let args = p["args"] as? [String: Any] ?? [:]
                if p["method"] as? String == "size" {
                    out = ["columns": 172, "rows": 51, "cell_width_px": 16, "cell_height_px": 34]
                    if let owner { out["owner"] = owner }
                } else if p["method"] as? String == "resize" {
                    sizing.append("resize \(args["columns"] as? Int ?? 0)x\(args["rows"] as? Int ?? 0)")
                } else if p["method"] as? String == "process" {
                    out = ["child": ["pid": Int(extraPID)], "foreground": ["pid": Int(processPID)]]
                } else {
                    formats += 1
                    delay = formatDelay
                    out = ["content": screen(formats)]
                }
            case "block.event":
                lock.lock()
                events.append(p)
                lock.unlock()
                failed = refuseEvents
            default: break
            }
            var reply: [String: Any] = ["type": "response", "id": id]
            if failed { reply["error"] = ["code": "not_found"] } else { reply["payload"] = out }
            if delay > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in json(fd, reply) }
            } else {
                json(fd, reply)
            }
        }
    }

    func output(_ text: String) { message(data, Data(text.utf8)) }
    func closeBlock() {
        json(control, ["type": "event", "payload": ["type": "session_event", "payload": [
            "session_id": "session:1", "event": ["type": "block_closed", "payload": ["block_id": "block:1"]]]]])
    }
    func ownerChanged(_ owner: String) {
        json(control, ["type": "event", "payload": ["type": "session_event", "payload": [
            "session_id": "session:1", "event": ["type": "block_owner_changed",
                                                 "payload": ["block_id": "block:1", "owner": owner]]]]])
    }
    func theme(_ json: String) { message(data, Self.marked(#"{"type":"theme",\#(json)}"#)) }
    func dropData() { shutdown(data, SHUT_RDWR) }
}

private func pump(_ seconds: Double = 3, until done: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

final class RexWireTests: XCTestCase {
    func testOnlyALocalSocketIsAServer() {
        XCTAssertEqual(RexWire.socketPath("unix:///Users/a/Application%20Support/rex/server.sock"), "/Users/a/Application Support/rex/server.sock")
        XCTAssertNil(RexWire.socketPath("rex://host:7777"))
        XCTAssertNil(RexWire.socketPath("ssh://host"))
        XCTAssertNil(RexWire.socketPath("unix://relativ"))
    }

    func testFramesSurviveMaskingAndSplitting() {
        for n in [0, 5, 126, 70000] {
            let payload = Data((0..<n).map { UInt8(truncatingIfNeeded: $0) })
            let frame = RexWire.frame(payload, opcode: 2, mask: [1, 2, 3, 4])
            var half = frame.prefix(frame.count - 1)
            var part = Data(half)
            XCTAssertNil(RexWire.parse(&part))
            half = frame
            var whole = Data(half)
            let got = RexWire.parse(&whole)
            XCTAssertEqual(got?.payload, payload)
            XCTAssertEqual(got?.opcode, 2)
            XCTAssertTrue(whole.isEmpty)
        }
    }

    func testTheSnapshotIsSkippedAndMessagesAreTakenOutOfTheOutput() {
        var stream = RexWire.Stream()
        var welcome = Data([0x81]) + Data(count: 23)
        welcome.append(contentsOf: (0..<8).map { UInt8((FakeRex.nonce >> (8 * $0)) & 255) })
        XCTAssertEqual(stream.feed(welcome), [])
        XCTAssertEqual(stream.feed(Data("GHOSTSNP\u{1b}binär".utf8)), [])
        let resize = FakeRex.marked(#"{"type":"resize","cols":80}"#)
        XCTAssertEqual(stream.feed(resize.prefix(5)), [])
        XCTAssertEqual(stream.feed(Data(resize.dropFirst(5))), [.control(["type": "resize", "cols": 80])])
        // Ein Kennzeichen mit fremder Zahl ist gewöhnliche Ausgabe.
        let forged = Data("\u{1b}_rex1;1;{}\u{1b}\\".utf8)
        XCTAssertEqual(stream.feed(forged), [.output(forged)])
        // Ein über zwei Nachrichten verteiltes echtes wird zusammengesetzt.
        let next = Data("abc".utf8) + FakeRex.marked(#"{"type":"child_exited"}"#) + Data("x".utf8)
        XCTAssertEqual(stream.feed(next.prefix(9)), [.output(Data("abc".utf8))])
        XCTAssertEqual(stream.feed(Data(next.dropFirst(9))), [.control(["type": "child_exited"]), .output(Data("x".utf8))])
    }

    func testALongHistoryKeepsTheModesAndTheEnd() {
        let head = Data("\u{1b}[?2004h\u{1b}]4;1;rgb:00/00/00\u{7}erste\r\nzweite".utf8)
        let tail = Data("ttenrein\r\nletzte\r\nende".utf8)
        XCTAssertEqual(String(decoding: RexWire.join(head: head, tail: tail), as: UTF8.self),
                       "\u{1b}[?2004h\u{1b}]4;1;rgb:00/00/00\u{7}\u{1b}[0mletzte\r\nende")
    }

    func testTheHelperMustRunInTheBlock() {
        let process: [String: Any] = ["child": ["pid": 10], "foreground": ["pid": 30], "ancestors": [["pid": 20]]]
        XCTAssertTrue(RexWire.runs([30, 10], in: process))
        XCTAssertTrue(RexWire.runs([99, 20], in: process))
        XCTAssertFalse(RexWire.runs([99, 98], in: process), "tmux oder fremde Umgebung")
        XCTAssertFalse(RexWire.runs([1], in: ["child": ["pid": 1]]))
    }
}

final class RexKeyTests: XCTestCase {
    private func event(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ text: String = "", _ plain: String = "") -> [String: Any] {
        RexKeys.event(code: code, flags: flags, text: text, plain: plain, repeated: false)
    }

    func testKeysWithoutTextCarryTheirPositionAndModifiers() {
        let up = event(126, [], "\u{f700}", "\u{f700}")
        XCTAssertEqual(up["key"] as? String, "arrow_up")
        XCTAssertEqual(up["text"] as? String, "")
        XCTAssertEqual(up["unshifted_codepoint"] as? Int, 0)
        let stop = event(8, .control, "\u{3}", "c")
        XCTAssertEqual(stop["key"] as? String, "key_c")
        XCTAssertEqual(stop["mods"] as? String, "ctrl")
        XCTAssertEqual(stop["text"] as? String, "")
        XCTAssertEqual(stop["unshifted_codepoint"] as? Int, 99)
        XCTAssertEqual(event(36, .shift, "\r", "\r")["mods"] as? String, "shift")
        XCTAssertEqual(event(53, [], "\u{1b}", "\u{1b}")["key"] as? String, "escape")
    }

    func testTheGermanLayoutKeepsItsCharacters() {
        // Option+L schreibt @, die Option ist dafür verbraucht.
        let at = event(37, .option, "@", "l")
        XCTAssertEqual(at["text"] as? String, "@")
        XCTAssertEqual(at["mods"] as? String, "alt")
        XCTAssertEqual(at["consumed_mods"] as? String, "alt")
        let umlaut = event(41, .shift, "Ö", "ö")
        XCTAssertEqual(umlaut["text"] as? String, "Ö")
        XCTAssertEqual(umlaut["consumed_mods"] as? String, "shift")
        XCTAssertEqual(umlaut["unshifted_codepoint"] as? Int, 246)
    }

    func testControlAndSpecialKeysSkipTheTextInput() {
        XCTAssertTrue(RexKeys.direct(code: 8, flags: .control, composing: false))
        XCTAssertTrue(RexKeys.direct(code: 126, flags: [], composing: false))
        XCTAssertFalse(RexKeys.direct(code: 24, flags: [], composing: false), "Tottaste ´")
        XCTAssertFalse(RexKeys.direct(code: 51, flags: [], composing: true), "Löschen beim Zusammensetzen")
        XCTAssertEqual(RexKeys.command("v", flags: .command), .paste)
        XCTAssertEqual(RexKeys.command("c", flags: .command), .copy)
        XCTAssertNil(RexKeys.command("c", flags: .control))
        XCTAssertNil(RexKeys.command("q", flags: .command))
    }

    func testALockedInputSendsNothing() {
        let input = TerminalInput()
        let board = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.rextest"))
        board.clearContents()
        board.setString("geheim", forType: .string)
        input.pasteboard = board
        var sent: [String] = []
        input.send = { t, _ in sent.append(t) }
        input.paste()
        input.insertText("a", replacementRange: NSRange())
        XCTAssertEqual(sent, [])
        input.enabled = true
        input.paste()
        input.insertText("é", replacementRange: NSRange())
        XCTAssertEqual(sent, ["paste", "key"])
    }

    func testADeadKeySendsOnlyTheFinishedCharacter() {
        let input = TerminalInput()
        input.enabled = true
        var sent: [[String: Any]] = []
        input.send = { _, p in sent.append(p) }
        input.setMarkedText("´", selectedRange: NSRange(), replacementRange: NSRange())
        XCTAssertTrue(input.hasMarkedText())
        XCTAssertTrue(sent.isEmpty)
        input.insertText("é", replacementRange: NSRange())
        XCTAssertEqual(sent.first?["text"] as? String, "é")
        XCTAssertFalse(input.hasMarkedText())
    }
}

final class RexLinkTests: XCTestCase {
    private var fake: FakeRex!
    private var seen: [RexUpdate] = []

    override func setUp() {
        fake = FakeRex()
        seen = []
    }
    override func tearDown() { fake.stop() }

    private func link(pids: [Int32] = [4242]) -> RexLink {
        let l = RexLink(server: fake.server, block: "block:1", pids: pids)
        l.onUpdates = { [unowned self] in seen += $0 }
        l.start()
        pump { seen.contains(.live) || seen.contains { if case .locked = $0 { return true } else { return false } } }
        return l
    }

    func testItShowsTheScreenThenTheOutputAndSendsToItsBlockOnly() {
        let l = link()
        XCTAssertEqual(seen.first, .screen(cols: 40, rows: 8, content: Data("hallo\r\n".utf8)))
        fake.output("welt")
        pump { seen.contains(.output(Data("welt".utf8))) }
        XCTAssertTrue(seen.contains(.output(Data("welt".utf8))))
        l.send("paste", ["text": "x"])
        pump { !fake.events.isEmpty }
        XCTAssertEqual(fake.events.first?["block_id"] as? String, "block:1")
        l.close()
    }

    private func locked(_ why: RexLock, _ l: RexLink, _ trigger: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        trigger()
        pump { l.lockReason != nil }
        XCTAssertEqual(l.lockReason, why, file: file, line: line)
        let before = fake.events.count
        l.send("paste", ["text": "danach"])
        pump(0.3) { false }
        XCTAssertEqual(fake.events.count, before, "gesperrt geht nichts hinaus", file: file, line: line)
    }

    func testTheColorsOfRexArriveOverTheDataStream() {
        let l = link()
        fake.theme(##""background":"#fbf3dd","scheme":"light","palette":["1=#c8432f"]"##)
        pump { seen.contains(.theme(RexTheme(background: 0xFBF3DD, palette: [1: 0xC8432F], dark: false))) }
        XCTAssertTrue(seen.contains(.theme(RexTheme(background: 0xFBF3DD, palette: [1: 0xC8432F], dark: false))))
        pump { fake.formats == 2 }
        XCTAssertEqual(fake.formats, 2, "die Palette kommt mit dem neuen Abbild")
        l.close()
    }

    func testTheClosedBlockLocks() {
        let l = link()
        locked(.ended, l) { fake.closeBlock() }
    }

    func testTheEndOfTheProgramLocks() {
        let l = link()
        locked(.ended, l) { fake.output(String(decoding: FakeRex.marked(#"{"type":"child_exited"}"#), as: UTF8.self)) }
    }

    func testALostConnectionLocks() {
        let l = link()
        locked(.lost, l) { fake.dropData() }
    }

    func testARefusedEventLocks() {
        let l = link()
        fake.refuseEvents = true
        l.send("paste", ["text": "a"])
        pump { l.lockReason != nil }
        XCTAssertEqual(l.lockReason, .ended)
    }

    func testAForeignBlockIsNeverOpened() {
        let l = link(pids: [7])
        XCTAssertEqual(l.lockReason, .elsewhere)
        l.send("paste", ["text": "a"])
        pump(0.3) { false }
        XCTAssertTrue(fake.events.isEmpty)
    }

    func testNoServerAndRemoteServersAreReported() {
        for server in ["unix:///tmp/brimsy-gibt-es-nicht.sock", "rex://anderswo:7777"] {
            let l = RexLink(server: server, block: "block:1", pids: [4242])
            var got: [RexUpdate] = []
            l.onUpdates = { got += $0 }
            l.start()
            pump { !got.isEmpty }
            XCTAssertEqual(got, [.locked(.noServer)])
        }
    }

    func testAnEndedSessionNeverReconnects() {
        let c = TerminalController(container: NSView())
        c.open(block: "block:1", server: fake.server, pids: [getpid()])
        pump { c.pane?.input.enabled == true }
        XCTAssertEqual(c.pane?.input.enabled, true)
        c.lock()
        XCTAssertEqual(c.pane?.input.enabled, false)
        let connections = fake.connections
        c.pane?.reconnect()
        pump(0.5) { false }
        XCTAssertEqual(fake.connections, connections)
        XCTAssertEqual(c.pane?.input.enabled, false)
        c.close()
    }

    func testAReusedPidNeverGetsInput() {
        let c = TerminalController(container: NSView())
        let real = TerminalController.startTime(getpid())!
        c.open(block: "block:1", server: fake.server, pids: [getpid()], start: real - 1)
        pump(0.5) { false }
        XCTAssertEqual(fake.connections, 0, "die PID gehört einem anderen Programm")
        XCTAssertEqual(c.pane?.input.enabled, false)
        c.close()
        // Während das Terminal offen ist.
        var start: UInt64? = real
        c.started = { _ in start }
        c.open(block: "block:1", server: fake.server, pids: [getpid()], start: real)
        pump { c.pane?.input.enabled == true }
        XCTAssertEqual(c.pane?.input.enabled, true)
        start = real + 1
        c.pane?.input.send("paste", ["text": "rm"])
        pump(0.5) { false }
        XCTAssertTrue(fake.events.isEmpty)
        XCTAssertEqual(c.pane?.input.enabled, false)
        let connections = fake.connections
        c.pane?.reconnect()
        pump(0.5) { false }
        XCTAssertEqual(fake.connections, connections)
        c.close()
    }

    func testAnExitedProgramIsNotConnectedToItsShell() {
        let c = TerminalController(container: NSView())
        c.open(block: "block:1", server: fake.server, pids: [99999, 4242])
        pump(0.5) { false }
        XCTAssertEqual(c.pane?.input.enabled, false)
        XCTAssertEqual(fake.connections, 0)
        c.close()
    }

    func testOutputDuringLoadingIsKeptAndComparedAgainAfterwards() {
        fake.formatDelay = 0.3
        fake.screen = { "stand \($0)\r\n" }
        let l = RexLink(server: fake.server, block: "block:1", pids: [4242])
        l.onUpdates = { [unowned self] in seen += $0 }
        l.start()
        pump { fake.formats == 1 }
        fake.output("unterwegs")
        pump { seen.contains(.live) }
        XCTAssertEqual(Array(seen.prefix(3)), [.screen(cols: 40, rows: 8, content: Data("stand 1\r\n".utf8)),
                                               .output(Data("unterwegs".utf8)), .live])
        // Danach Ruhe: ein zweiter, sauberer Stand, dann kein weiterer.
        pump { fake.formats == 2 && seen.filter { $0 == .live }.count == 2 }
        XCTAssertTrue(seen.contains(.screen(cols: 40, rows: 8, content: Data("stand 2\r\n".utf8))))
        pump(1) { false }
        XCTAssertEqual(fake.formats, 2)
        l.close()
    }

    func testContinuousOutputNeverStopsTheComparisonForGood() {
        fake.formatDelay = 0.1
        let l = RexLink(server: fake.server, block: "block:1", pids: [4242])
        l.onUpdates = { [unowned self] in seen += $0 }
        l.start()
        pump { fake.formats == 1 }
        var sent = 0
        // Ohne Pause: mehr als dreimal wird trotzdem abgeglichen, in wachsenden Abständen.
        let end = Date().addingTimeInterval(9)
        while Date() < end {
            fake.output("z\(sent)\r\n")
            sent += 1
            pump(0.05) { false }
        }
        let busy = fake.formats
        XCTAssertGreaterThanOrEqual(busy, 4)
        XCTAssertLessThanOrEqual(busy, 6)
        // Sobald Ruhe ist, genau noch ein sauberer Stand.
        pump(1) { false }
        XCTAssertEqual(fake.formats, busy + 1)
        pump(1) { false }
        XCTAssertEqual(fake.formats, busy + 1)
        l.close()
    }

    private func opened(_ limit: Double = 3) -> Int {
        var done = 0
        RexLink.showInApp(server: fake.server, block: "block:1", limit: limit) { done += 1 }
        pump(limit + 2) { done > 0 }
        pump(0.3) { false }
        return done
    }

    func testOpenInRexWorksAfterTheSessionHasEnded() {
        let c = TerminalController(container: NSView())
        c.open(block: "block:1", server: fake.server, pids: [getpid()])
        pump { c.pane?.input.enabled == true }
        c.lock()
        pump { fake.methods.last == "session.detach" }
        var done = 0
        c.showInApp { done += 1 }
        pump { done > 0 }
        XCTAssertEqual(done, 1)
        XCTAssertEqual(fake.focused, ["block:1"])
        c.close()
    }

    func testOpenInRexIsDoneEvenWithoutTheBlockOrAnAnswer() {
        fake.noBlock = true
        XCTAssertEqual(opened(), 1)
        fake.noBlock = false
        fake.mute = true
        let start = Date()
        XCTAssertEqual(opened(0.5), 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(fake.focused, [])
    }

    func testAHiddenWindowGivesTheBlockBackUnlessTheKeyboardIsInIt() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        var commands: [String] = []
        c.command = { commands.append($0["cmd"] as? String ?? "") }
        c.open(block: "block:1", server: fake.server, pids: [getpid()])
        pump { c.pane?.input.enabled == true }
        window.makeFirstResponder(c.pane?.input)
        c.windowHidden()
        XCTAssertNotNil(c.pane)
        XCTAssertFalse(commands.contains("outside"))
        window.makeFirstResponder(nil)
        c.windowHidden()
        XCTAssertNil(c.pane)
        XCTAssertTrue(commands.contains("outside"))
        pump { fake.methods.last == "session.detach" }
        XCTAssertEqual(Array(fake.sizing.suffix(2)), ["disown", "resize 172x51"])
    }

    func testTheGuardSetsTheOldSizeBack() {
        // Im Faden: der Wächter wartet blockierend auf die Antworten.
        var done = false
        let server = fake.server
        DispatchQueue.global().async {
            RexLink.restore(server: server, block: "block:1", old: (80, 24), ours: (172, 51))
            DispatchQueue.main.async { done = true }
        }
        pump { done }
        XCTAssertEqual(fake.sizing, ["resize 80x24"])
    }

    func testADeadGuardDoesNotTakeTheAppWithIt() throws {
        let before = signal(SIGPIPE, SIG_DFL)
        defer { signal(SIGPIPE, before) }
        let sentry = try XCTUnwrap(RexGuard(executable: URL(fileURLWithPath: "/usr/bin/true"), server: fake.server,
                                            block: "block:1", old: (80, 24), ours: (100, 30)))
        sentry.process.waitUntilExit()
        sentry.dismiss()
    }

    func testClosingDetachesAndSaysGoodbye() {
        let l = link()
        l.close()
        pump { fake.closes == 2 }
        XCTAssertEqual(fake.methods.last, "session.detach")
        XCTAssertEqual(fake.closes, 2)
    }

    func testCopyingWithoutASelectionKeepsTheClipboard() {
        let pane = TerminalPane()
        pane.fit(cols: 20, rows: 4)
        pane.show(Data("auswahl".utf8))
        let board = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.rextest.copy"))
        board.clearContents()
        board.setString("vorher", forType: .string)
        pane.input.pasteboard = board
        pane.input.copySelection()
        XCTAssertEqual(board.string(forType: .string), "vorher")
        pane.term.selectAll()
        pane.input.copySelection()
        XCTAssertTrue(board.string(forType: .string)?.hasPrefix("auswahl") == true)
    }

    private func notch(_ pane: TerminalPane, _ w: CGFloat = 2752, _ h: CGFloat = 1152) {
        pane.area = NotchLayout.terminalArea(frame: CGRect(x: 0, y: 0, width: w, height: h),
                                             visible: CGRect(x: 0, y: 0, width: w, height: h - 30), bar: 30, notch: 0, scale: 1)
    }

    func testTheFontIsTheOneOfRexAndTheNotchHasAFixedSize() {
        XCTAssertEqual(TerminalPane.pointSize(cell: CGSize(width: 16, height: 34), backing: 2), 13)
        XCTAssertEqual(TerminalPane.pointSize(cell: CGSize(width: 9, height: 18), backing: 1), 14)
        XCTAssertEqual(TerminalPane.pointSize(cell: CGSize(width: 16, height: 34), backing: 1), 13, "Rex auf dem anderen Monitor")
        XCTAssertEqual(TerminalPane.pointSize(cell: CGSize(width: 9, height: 18), backing: 2), 14)
        XCTAssertEqual(TerminalPane.pointSize(cell: nil, backing: 2), 14)
        XCTAssertEqual(TerminalPane.pointSize(cell: CGSize(width: 8, height: 16), backing: 2), 14, "Ersatzwert ohne Fenster")
        let pane = TerminalPane()
        notch(pane)
        XCTAssertEqual(pane.area, CGSize(width: 1080, height: 648))
        notch(pane, 900, 600)
        XCTAssertLessThan(pane.area.width, 900)
        XCTAssertLessThan(pane.area.height, 600 - 52)
    }

    func testTheGridFillsTheNotchWhereverTheCursorIs() {
        let pane = TerminalPane()
        notch(pane)
        for size in [CGFloat(13), 14] {
            pane.setFont(size)
            let grid = pane.grid
            pane.fit(cols: grid.cols, rows: grid.rows)
            pane.frame = NSRect(origin: .zero, size: pane.area)
            pane.layout()
            XCTAssertEqual(pane.term.font.pointSize, size)
            // Volle Breite und Höhe: höchstens eine Zelle bleibt frei.
            XCTAssertGreaterThan(pane.term.frame.width, pane.area.width - pane.cell.width - 1)
            XCTAssertGreaterThan(pane.term.frame.height, pane.area.height - pane.cell.height - 1)
            for content in ["\u{1b}[1;1Hoben", "\u{1b}[\(grid.rows);1Hunten"] {
                pane.show(Data(content.utf8))
                XCTAssertEqual(pane.term.terminal.rows, grid.rows)
                XCTAssertEqual(pane.term.frame.origin, .zero)
                XCTAssertLessThanOrEqual(pane.term.frame.height, pane.bounds.height + 1)
                XCTAssertLessThanOrEqual(pane.term.frame.width, pane.bounds.width + 1)
            }
        }
    }

    /// Ein anderer Client bestimmt eine größere Größe: die Schrift bleibt.
    func testAForeignBiggerGridKeepsTheFontAndStartsAtTheBottom() {
        let pane = TerminalPane()
        notch(pane)
        pane.fit(cols: 172, rows: 51)
        XCTAssertEqual(pane.term.font.pointSize, TerminalPane.fallbackSize)
        pane.frame = NSRect(origin: .zero, size: pane.area)
        pane.layout()
        let over = pane.term.frame.height - pane.area.height
        XCTAssertEqual(pane.term.frame.origin.y, -over.rounded(), accuracy: 1)
        XCTAssertTrue(pane.input.pan(0, 10_000))
        XCTAssertEqual(pane.term.frame.origin.y, 0, accuracy: 1)
        XCTAssertFalse(pane.input.pan(0, 10), "oben angekommen gehört das Rad wieder dem Terminal")
    }

    private func owned(_ owner: String?) -> (RexLink, () -> CGSize?) {
        fake.owner = owner
        var cell: CGSize?
        let l = RexLink(server: fake.server, block: "block:1", pids: [4242])
        l.plan = { cell = $0; return (130, 40) }
        l.onUpdates = { [unowned self] in seen += $0 }
        l.start()
        pump { seen.contains(.live) }
        return (l, { cell })
    }

    func testOwnershipAndSizeAreTakenAndGivenBackToThePreviousOwner() {
        let (l, cell) = owned("client:mac")
        XCTAssertEqual(cell(), CGSize(width: 16, height: 34))
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40"])
        l.close()
        pump { fake.methods.last == "session.detach" }
        // Rex gibt dem früheren Besitzer seine Größe selbst.
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40", "disown"])
    }

    func testWithoutAPreviousOwnerTheOldSizeIsSetBack() {
        let (l, _) = owned(nil)
        l.close()
        pump { fake.methods.last == "session.detach" }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40", "disown", "resize 172x51"])
    }

    func testTheSessionsEndGivesTheSizeBackEvenWhenClosedRightAfter() {
        let (l, _) = owned(nil)
        l.lock(.ended)
        l.close()
        pump { fake.methods.last == "session.detach" }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40", "disown", "resize 172x51"])
    }

    func testAPhonesCellIsNotTakenOver() {
        let (l, cell) = owned("client:iphone")
        XCTAssertNil(cell())
        l.close()
    }

    func testAnotherClientIsNotFoughtAndAClickTakesOverAgain() {
        let (l, _) = owned("client:mac")
        fake.ownerChanged("client:mac")
        pump { seen.contains(.foreign(true)) }
        XCTAssertTrue(seen.contains(.foreign(true)))
        pump(0.5) { false }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40"], "nicht zurückkämpfen")
        l.reclaim()
        pump { fake.sizing.count == 3 }
        XCTAssertEqual(fake.sizing.last, "own take")
        fake.ownerChanged("client:wir")
        pump { seen.contains(.foreign(false)) }
        XCTAssertTrue(seen.contains(.foreign(false)))
        l.close()
    }

    func testAChangeOfTheMacHandsTheBlockBackForAMomentToGetRexColors() {
        let (l, _) = owned("client:mac")
        fake.theme(##""foreground":"#4d3f33","background":"#fbf3dd","scheme":"light""##)
        pump { seen.contains { if case .theme = $0 { return true } else { return false } } }
        // Passt schon: nichts abgeben.
        l.recolor(dark: false)
        pump(RexLink.appearanceWait + 0.3) { false }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40"])
        l.recolor(dark: true)
        pump { fake.sizing.count == 5 }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40", "disown", "own take", "resize 130x40"])
        XCTAssertFalse(seen.contains(.foreign(true)))
        XCTAssertNil(l.lockReason)
        l.close()
    }

    func testAClientThatTakesTheBlockMeanwhileKeepsIt() {
        let (l, _) = owned("client:mac")
        fake.theme(##""foreground":"#4d3f33","background":"#fbf3dd","scheme":"light""##)
        pump { seen.contains { if case .theme = $0 { return true } else { return false } } }
        fake.takenBy = "client:iphone"
        l.recolor(dark: true)
        pump { seen.contains(.foreign(true)) }
        XCTAssertEqual(fake.sizing, ["own take", "resize 130x40", "disown"])
        l.close()
    }

    func testColorsDuringLoadingBringAnotherPicture() {
        fake.formatDelay = 0.4
        let l = RexLink(server: fake.server, block: "block:1", pids: [4242])
        l.onUpdates = { [unowned self] in seen += $0 }
        l.start()
        pump { fake.formats == 1 }
        fake.theme(##""background":"#fbf3dd""##)
        pump { fake.formats == 2 }
        XCTAssertEqual(fake.formats, 2)
        l.close()
    }

    func testImagesSurviveAReload() {
        final class Answers: TerminalViewDelegate {
            var got = ""
            func send(source: TerminalView, data: ArraySlice<UInt8>) { got += String(decoding: data, as: UTF8.self) }
            func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
            func setTerminalTitle(source: TerminalView, title: String) {}
            func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
            func scrolled(source: TerminalView, position: Double) {}
            func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
            func clipboardCopy(source: TerminalView, content: Data) {}
        }
        let pane = TerminalPane()
        pane.fit(cols: 40, rows: 10)
        let answers = Answers()
        pane.term.terminalDelegate = answers
        pane.show(Data("titel\r\n".utf8))
        // Ein Pixel, über zwei Nachrichten verteilt.
        let image = Data("\u{1b}_Ga=T,f=24,s=1,v=1,i=5;/wAA\u{1b}\\".utf8)
        pane.output(Data(image.prefix(9)))
        pane.output(Data(image.dropFirst(9)))
        XCTAssertEqual(pane.images.count, 1)
        pane.show(Data("titel\r\n".utf8))
        answers.got = ""
        pane.output(Data("\u{1b}_Ga=p,i=5,p=9\u{1b}\\".utf8))
        XCTAssertTrue(answers.got.contains("OK"), answers.got.debugDescription)
        pane.output(Data("\u{1b}_Ga=d,d=A\u{1b}\\".utf8))
        XCTAssertEqual(pane.images.count, 0)
    }

    func testAFocusedTerminalIsNeverGivenUpByItself() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        var commands: [String] = []
        c.command = { commands.append($0["cmd"] as? String ?? "") }
        // Der Helfer läuft nicht in diesem Block: erst mit Fokus, dann wird gesperrt statt geschlossen.
        fake.processPID = 1
        fake.extraPID = 1
        c.open(block: "block:1", server: fake.server, pids: [getpid()])
        window.makeFirstResponder(c.pane?.input)
        pump { c.link?.lockReason != nil && c.pane?.message != nil && c.pane?.isHidden == false }
        pump(0.3) { false }
        XCTAssertFalse(commands.contains("terminal_unavailable"), "\(commands)")
        XCTAssertTrue(window.firstResponder === c.pane?.input)
        XCTAssertEqual(c.pane?.input.enabled, false)
        c.lock()
        XCTAssertTrue(window.firstResponder === c.pane?.input)
        // Cmd+Q und andere Kürzel erreichen niemanden.
        let quit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                    context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)!
        XCTAssertEqual(c.pane?.input.performKeyEquivalent(with: quit), true)
        c.close()
    }

    func testNothingConnectsUntilATerminalIsOpened() {
        // Ohne Auftrag der Brücke (Schalter aus) entsteht weder Ansicht noch Verbindung.
        let c = TerminalController(container: NSView())
        c.lock()
        c.place(.zero)
        c.close()
        pump(0.3) { false }
        XCTAssertNil(c.link)
        XCTAssertNil(c.pane)
        XCTAssertEqual(fake.connections, 0)
    }
}

/// Rundlauf mit einem echten Rex in einem eigens angelegten Testterminal:
/// `BRIMSY_REX_PANE=<block>,<pid>,<protokoll>,<modus>`. Sonst übersprungen.
final class RexRealTests: XCTestCase {
    private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], _ plain: String? = nil) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: plain ?? chars, isARepeat: false, keyCode: code)!
    }

    func testTheRoundTripArrivesExactly() throws {
        let env = ProcessInfo.processInfo.environment
        let parts = (env["BRIMSY_REX_PANE"] ?? "").split(separator: ",").map(String.init)
        try XCTSkipUnless(parts.count == 4, "ohne Testterminal")
        let (block, pid, log, mode) = (parts[0], Int32(parts[1])!, URL(fileURLWithPath: parts[2]), parts[3])
        let server = env["BRIMSY_REX_SERVER"] ?? ""
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        var commands: [String] = []
        c.command = { commands.append($0["cmd"] as? String ?? "") }
        c.open(block: block, server: server, pids: [pid])
        let pane = try XCTUnwrap(c.pane)
        pane.frame = window.contentView!.bounds
        pane.layout()
        pump { pane.input.enabled }
        XCTAssertTrue(pane.input.enabled, pane.message ?? "")
        XCTAssertTrue(commands.contains("terminal_size"))
        pump(0.6) { false }
        let screen = { () -> String in
            let t = pane.term.terminal!
            return (0..<t.rows).map { y in String((0..<t.cols).compactMap { t.getCharacter(col: $0, row: y) }).replacingOccurrences(of: "\0", with: "") }
                .joined(separator: "\n")
        }
        XCTAssertTrue(screen().contains("BEREIT rot gruen"), screen())
        XCTAssertTrue(screen().contains("日本") && screen().contains("ä") && screen().contains("😀"), screen())
        let input = pane.input
        var plain: [UInt16: String] = [8: "c", 37: "l", 36: "\r"]
        input.plain = { plain[$0.keyCode] ?? $0.charactersIgnoringModifiers ?? "" }
        let type = { (e: NSEvent) in
            input.keyDown(with: e)
            pump(0.15) { false }
        }
        var expected = Data()
        let expect = { (s: String) in expected.append(Data(s.utf8)) }
        type(key(4, "h"))
        type(key(34, "i"))
        expect("hi")
        type(key(36, "\r"))
        expect(mode == "kitty" ? "\r" : "\r")
        type(key(53, "\u{1b}"))
        expect(mode == "kitty" ? "\u{1b}[27u" : "\u{1b}")
        type(key(126, "\u{f700}", [.numericPad, .function]))
        type(key(125, "\u{f701}", [.numericPad, .function]))
        type(key(124, "\u{f703}", [.numericPad, .function]))
        type(key(123, "\u{f702}", [.numericPad, .function]))
        expect("\u{1b}[A\u{1b}[B\u{1b}[C\u{1b}[D")
        type(key(8, "\u{3}", .control, "c"))
        expect(mode == "kitty" ? "\u{1b}[99;5u" : "\u{3}")
        for (code, ch) in [(41, "ö"), (39, "ä"), (33, "ü"), (27, "ß")] { type(key(UInt16(code), ch)) }
        type(key(41, "Ö", .shift, "Ö"))
        expect("öäüßÖ")
        type(key(37, "@", .option, "l"))
        expect("@")
        // Tottaste: erst das Zusammengesetzte geht hinaus.
        input.setMarkedText("´", selectedRange: NSRange(), replacementRange: NSRange())
        pump(0.15) { false }
        input.insertText("é", replacementRange: NSRange())
        pump(0.15) { false }
        expect("é")
        if mode == "kitty" {
            type(key(36, "\r", .shift))
            expect("\u{1b}[13;2u")
        }
        let board = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.rextest"))
        board.clearContents()
        board.setString("zeile eins\nzeile zwei 😀 日本\n", forType: .string)
        input.pasteboard = board
        input.paste()
        pump(0.5) { false }
        let got = (try? Data(contentsOf: log)) ?? Data()
        let pasted = String(decoding: got.suffix(from: min(expected.count, got.count)), as: UTF8.self)
        XCTAssertEqual(String(decoding: got.prefix(expected.count), as: UTF8.self).debugDescription,
                       String(decoding: expected, as: UTF8.self).debugDescription)
        // Zeilenenden setzt Rex beim Einfügen selbst; die Klammer bleibt.
        XCTAssertTrue(pasted == "\u{1b}[200~zeile eins\nzeile zwei 😀 日本\n\u{1b}[201~"
                      || pasted == "\u{1b}[200~zeile eins\rzeile zwei 😀 日本\r\u{1b}[201~", pasted.debugDescription)
        print("REXSCREEN\n\(screen())\nREXSCREEN-ENDE size=\(pane.term.terminal.cols)x\(pane.term.terminal.rows) frame=\(pane.term.frame.size)")
        // Viel Ausgabe (hier: viel Eingabe, die das Programm zurückschreibt).
        input.send("paste", ["text": String(repeating: "x", count: 200_000)])
        pump(1.5) { false }
        XCTAssertTrue(input.enabled)
        // Das Programm endet: sofort gesperrt.
        kill(pid, SIGTERM)
        pump { !input.enabled }
        XCTAssertFalse(input.enabled)
        XCTAssertEqual(c.link?.lockReason, .ended)
        c.close()
        XCTAssertNil(c.pane)
    }
}

/// Das ganze Raster gegen ein echtes Rex: `BRIMSY_REX_SCREEN=<block>,<pid>`,
/// darin das Prüfprogramm (liest `go <s>;`, schreibt dann so lange und stoppt).
/// Die Sitzung heißt `brimsy-test`. Sonst übersprungen.
final class RexRealScreenTests: XCTestCase {
    private var rex = "", block = ""

    private func run(_ args: [String]) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: rex)
        p.arguments = args
        p.standardOutput = out
        try? p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let t = { (v: timeval) in Double(v.tv_sec) + Double(v.tv_usec) / 1e6 }
        return t(u.ru_utime) + t(u.ru_stime)
    }

    private func trimmed(_ lines: [String]) -> [String] {
        lines.map { String($0.reversed().drop { $0 == " " }.reversed()) }
    }

    private func screen(_ pane: TerminalPane) -> [String] {
        let t = pane.term.terminal!
        return trimmed((0..<t.rows).map { y in
            var line = "", x = 0
            while x < t.cols {
                let c = t.getCharacter(col: x, row: y) ?? " "
                line.append(c == "\0" ? " " : c)
                x += max(Int(t.getCharData(col: x, row: y)?.width ?? 1), 1)
            }
            return line
        })
    }

    private func captured(_ rows: Int) -> [String] {
        var lines = run(["capture", "-s", "brimsy-test", "-b", block]).components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return trimmed(Array(lines.suffix(rows)))
    }

    func testTheWholeGridArrivesAndFollows() throws {
        let env = ProcessInfo.processInfo.environment
        let parts = (env["BRIMSY_REX_SCREEN"] ?? "").split(separator: ",").map(String.init)
        try XCTSkipUnless(parts.count == 2, "ohne Testterminal")
        block = parts[0]
        rex = env["BRIMSY_REX_CLI"] ?? ""
        let server = env["BRIMSY_REX_SERVER"] ?? ""
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 2000, height: 1100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        c.area = { NotchLayout.terminalArea(frame: CGRect(x: 0, y: 0, width: 2752, height: 1152),
                                             visible: CGRect(x: 0, y: 0, width: 2752, height: 1122), bar: 30, notch: 0, scale: 1) }
        var asked: [[String: Any]] = []
        c.command = { asked.append($0) }
        c.open(block: block, server: server, pids: [Int32(parts[1])!])
        let pane = try XCTUnwrap(c.pane)
        let shape = { () -> CGSize in
            let last = asked.last { $0["cmd"] as? String == "terminal_size" } ?? [:]
            return CGSize(width: (last["w"] as? CGFloat ?? 0) - 20, height: (last["h"] as? CGFloat ?? 0) - 52)
        }
        let fill = { pane.frame = NSRect(origin: .zero, size: shape()); pane.layout() }
        pump(6) { pane.input.enabled }
        XCTAssertTrue(pane.input.enabled, pane.message ?? "")
        fill()
        pump(2) { false }
        let grid = pane.grid
        XCTAssertEqual([pane.term.terminal.cols, pane.term.terminal.rows], [grid.cols, grid.rows])
        XCTAssertEqual(pane.term.frame.origin, .zero)
        XCTAssertEqual(screen(pane), captured(grid.rows), "stiller Stand")
        print("REXGRID \(grid.cols)x\(grid.rows) Schrift \(pane.term.font.pointSize)")
        var t0 = cpu()
        pump(5) { false }
        print("REXCPU still \(String(format: "%.2f", (cpu() - t0) / 5 * 100)) %  Raster \(shape())")
        // Dauerausgabe schon beim Verbinden: schließen und mittendrin neu öffnen.
        pane.input.send("paste", ["text": "go 14;"])
        pump(1) { false }
        c.open(block: block, server: server, pids: [Int32(parts[1])!])
        let busy = try XCTUnwrap(c.pane)
        pump(6) { busy.input.enabled }
        busy.frame = NSRect(origin: .zero, size: shape())
        busy.layout()
        t0 = cpu()
        pump(5) { false }
        print("REXCPU Ausgabe (ohne Zeichnen) \(String(format: "%.1f", (cpu() - t0) / 5 * 100)) %")
        let rep = try XCTUnwrap(busy.bitmapImageRepForCachingDisplay(in: busy.bounds))
        t0 = cpu()
        let draw = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in busy.cacheDisplay(in: busy.bounds, to: rep) }
        pump(4) { false }
        draw.invalidate()
        print("REXCPU Ausgabe (30 volle Bilder/s) \(String(format: "%.1f", (cpu() - t0) / 4 * 100)) %")
        pump(20) { self.screen(busy).first?.hasPrefix("FERTIG") == true }
        pump(3) { false }
        XCTAssertTrue(screen(busy).first?.hasPrefix("FERTIG") == true)
        XCTAssertEqual(screen(busy), captured(grid.rows), "nach Dauerausgabe")
        XCTAssertEqual(busy.term.frame.origin, .zero)
        print("REXSCREEN\n\(screen(busy).joined(separator: "\n"))\nREXSCREEN-ENDE")
        c.close()
        pump(2) { false }
        print("REXSIZEAFTER \(run(["block", "call", "size", "-s", "brimsy-test", "-b", block]))")
        print("REXCLIENTS\n\(run(["client", "list"]))")
    }
}

final class RexZoomTests: XCTestCase {
    private var fake: FakeRex!
    override func setUp() { fake = FakeRex() }
    override func tearDown() { fake.stop() }

    func testThePlusMinusAndZeroKeysOfBothLayouts() {
        // US: Cmd+= und Cmd+Umschalt+=; deutsch: die Taste „+“; dazu der Ziffernblock.
        for c in ["=", "+"] { XCTAssertEqual(RexKeys.zoom(c, flags: .command), .bigger) }
        XCTAssertEqual(RexKeys.zoom("+", flags: [.command, .shift]), .bigger)
        XCTAssertEqual(RexKeys.zoom("+", flags: [.command, .numericPad]), .bigger)
        XCTAssertEqual(RexKeys.zoom("-", flags: .command), .smaller)
        XCTAssertEqual(RexKeys.zoom("-", flags: [.command, .numericPad]), .smaller)
        XCTAssertEqual(RexKeys.zoom("0", flags: .command), .reset)
        XCTAssertNil(RexKeys.zoom("+", flags: []))
        XCTAssertNil(RexKeys.zoom("-", flags: [.command, .control]))
        XCTAssertNil(RexKeys.zoom("0", flags: [.command, .option]))
        XCTAssertNil(RexKeys.zoom("v", flags: .command))
    }

    func testStepsOfOnePointWithinTheLimits() {
        XCTAssertEqual(RexKeys.zoomed(0, .bigger, base: 14), 1)
        XCTAssertEqual(RexKeys.zoomed(1, .smaller, base: 14), 0)
        XCTAssertEqual(RexKeys.zoomed(5, .reset, base: 14), 0)
        XCTAssertEqual(RexKeys.zoomed(10, .bigger, base: 14), 10, "24 ist die Grenze")
        XCTAssertEqual(RexKeys.zoomed(-5, .smaller, base: 14), -5, "9 ist die Grenze")
        // Ein Unterschied aus einer Session mit anderer Schrift wirkt begrenzt.
        XCTAssertEqual(RexKeys.size(base: 20, delta: 10), 24)
        XCTAssertEqual(RexKeys.zoomed(10, .smaller, base: 20), 3)
    }

    func testTheKeysNeverReachTheTerminal() {
        let input = TerminalInput()
        var sent = 0, steps: [RexKeys.Zoom] = []
        input.send = { _, _ in sent += 1 }
        input.zoom = { steps.append($0) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(input)
        let key = { (c: String, code: UInt16) in
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                             context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
        }
        XCTAssertFalse(input.performKeyEquivalent(with: key("+", 30)), "ohne Tastaturfokus")
        window.makeFirstResponder(input)
        input.enabled = true
        XCTAssertTrue(input.performKeyEquivalent(with: key("+", 30)))
        input.keyDown(with: key("-", 44))
        input.enabled = false
        input.keyDown(with: key("0", 29))
        XCTAssertEqual(steps, [.bigger, .smaller, .reset])
        XCTAssertEqual(sent, 0)
    }

    private func opened(zoom: Int) -> (TerminalController, NSWindow, () -> [Int]) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        var stored: [Int] = []
        c.command = { if $0["cmd"] as? String == "terminal_zoom" { stored.append($0["zoom"] as! Int) } }
        fake.owner = "client:mac"
        c.open(block: "block:1", server: fake.server, pids: [getpid()], zoom: zoom)
        pump { c.pane?.input.enabled == true }
        return (c, window, { stored })
    }

    private var resizes: [String] { fake.sizing.filter { $0.hasPrefix("resize") } }

    func testKeyBurstsGiveOneResizeAndTheRememberedSizeApplies() {
        let (c, window, stored) = opened(zoom: 2)
        // Rex: Zelle 34 px bei 2x = 13 pt, plus gemerkte 2.
        XCTAssertEqual(c.pane?.fontSize, 15)
        XCTAssertEqual(resizes.count, 1)
        window.makeFirstResponder(c.pane?.input)
        for _ in 0..<3 { c.pane?.input.zoom(.bigger) }
        XCTAssertEqual(c.pane?.fontSize, 18, "die Darstellung folgt sofort")
        XCTAssertEqual(stored(), [3, 4, 5])
        pump(1) { false }
        XCTAssertEqual(resizes.count, 2, "\(fake.sizing)")
        let grid = c.pane!.grid
        XCTAssertEqual(resizes.last, "resize \(grid.cols)x\(grid.rows)")
        XCTAssertTrue(window.firstResponder === c.pane?.input)
        c.pane?.input.zoom(.reset)
        XCTAssertEqual(c.pane?.fontSize, 13)
        XCTAssertEqual(stored().last, 0)
        pump(1) { false }
        XCTAssertEqual(resizes.count, 3)
        c.close()
        pump { fake.methods.last == "session.detach" }
        XCTAssertEqual(fake.sizing.last, "disown", "der frühere Besitzer bekommt seine Größe von Rex")
    }

    func testAForeignOwnerIsNotFoughtOnlyTheViewChanges() {
        let (c, _, _) = opened(zoom: 0)
        fake.ownerChanged("client:iphone")
        pump { c.pane?.foreign != nil }
        c.pane?.input.zoom(.bigger)
        XCTAssertEqual(c.pane?.fontSize, 14)
        pump(1) { false }
        XCTAssertEqual(resizes.count, 1, "\(fake.sizing)")
        // Erst wieder unsere: dann die passende Größe.
        c.link?.reclaim()
        pump { fake.sizing.last == "own take" && fake.sizing.count == 3 }
        fake.ownerChanged("client:wir")
        pump { resizes.count == 2 }
        let grid = c.pane!.grid
        XCTAssertEqual(resizes.last, "resize \(grid.cols)x\(grid.rows)")
        c.close()
    }

    func testHistoryPlaceAndSelectionSurviveAnotherSize() {
        let pane = TerminalPane()
        pane.fit(cols: 60, rows: 10)
        let content = Data(((0..<80).map { "zeile \($0)" } + ["merkmich"] + (0..<20).map { "danach \($0)" }).joined(separator: "\r\n").utf8)
        pane.show(content)
        pane.term.scroll(toPosition: 0.5)
        pane.resizeFont(16)
        XCTAssertLessThan(pane.term.scrollPosition, 1)
        XCTAssertNotEqual(pane.term.scrollPosition, 0)
        XCTAssertEqual(pane.term.findNext("merkmich"), true)
        pane.resizeFont(18)
        pane.show(content)
        XCTAssertEqual(pane.term.getSelection(), "merkmich")
    }
}

/// Gegen ein echtes Rex, nur in der eigens angelegten Sitzung `brimsy-test`:
/// `BRIMSY_REX_ZOOM=<block>,<pid>`.
final class RexRealZoomTests: XCTestCase {
    func testBiggerSmallerBackAndTheOldSizeReturns() throws {
        let env = ProcessInfo.processInfo.environment
        let parts = (env["BRIMSY_REX_ZOOM"] ?? "").split(separator: ",").map(String.init)
        try XCTSkipUnless(parts.count == 2, "ohne Testterminal")
        let block = parts[0], server = env["BRIMSY_REX_SERVER"] ?? "", rex = env["BRIMSY_REX_CLI"] ?? ""
        let size = { () -> String in
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: rex)
            p.arguments = ["capture", "-s", "brimsy-test", "-b", block]
            p.standardOutput = out
            try? p.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return text.components(separatedBy: "\n").last { $0.contains("SIZE ") }?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }
        let before = size()
        XCTAssertFalse(before.isEmpty)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let c = TerminalController(container: window.contentView!)
        c.open(block: block, server: server, pids: [Int32(parts[1])!])
        pump(8) { c.pane?.input.enabled == true }
        XCTAssertEqual(c.pane?.input.enabled, true, c.pane?.message ?? "")
        window.makeFirstResponder(c.pane?.input)
        var seen: [String] = []
        let check = { (step: RexKeys.Zoom?) in
            if let step { c.pane?.input.zoom(step) }
            pump(2) { false }
            let grid = c.pane!.grid
            XCTAssertEqual(size(), "SIZE \(grid.rows) \(grid.cols)")
            XCTAssertEqual([c.pane!.term.terminal.cols, c.pane!.term.terminal.rows], [grid.cols, grid.rows])
            seen.append("\(c.pane!.fontSize)pt \(grid.cols)x\(grid.rows)")
        }
        check(nil)
        check(.bigger)
        check(.bigger)
        check(.smaller)
        check(.reset)
        c.close()
        pump(3) { size() == before }
        XCTAssertEqual(size(), before)
        print("REXZOOM vorher \(before); \(seen.joined(separator: ", ")); danach \(size())")
    }
}

/// Markieren mit der Maus, über die Ereignisfunktionen der Eingabe.
final class RexSelectionTests: XCTestCase {
    private var pane: TerminalPane!
    private var window: NSWindow!
    private var board: NSPasteboard!
    private var sent: [String] = []

    override func setUp() {
        pane = TerminalPane()
        pane.fit(cols: 40, rows: 10)
        pane.frame = NSRect(origin: .zero, size: pane.term.frame.size)
        window = NSWindow(contentRect: pane.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = pane
        pane.layout()
        board = NSPasteboard(name: NSPasteboard.Name("de.keks.brimsy.rextest.select"))
        board.clearContents()
        pane.input.pasteboard = board
        pane.input.enabled = true
        sent = []
        pane.input.send = { [weak self] type, p in self?.sent.append(type == "mouse" ? "\(p["action"] as! String)" : type) }
    }

    override func tearDown() {
        window.close()
        board.releaseGlobally()
    }

    private func show(_ lines: [String], mouse: Bool = false, alternate: Bool = false) {
        let modes = (alternate ? "\u{1b}[?1049h" : "") + (mouse ? "\u{1b}[?1000h\u{1b}[?1002h\u{1b}[?1006h" : "")
        // Der zweite Puffer behält über das Zurücksetzen seine Schreibstelle.
        pane.show(Data((modes + "\u{1b}[H\u{1b}[2J" + lines.joined(separator: "\r\n")).utf8))
    }

    private func event(_ type: NSEvent.EventType, _ col: Int, _ row: Int, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        let c = pane.cell
        let p = NSPoint(x: (CGFloat(col) + 0.5) * c.width, y: pane.term.bounds.height - (CGFloat(row) + 0.5) * c.height)
        return NSEvent.mouseEvent(with: type, location: pane.term.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func click(_ col: Int, _ row: Int, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        pane.input.mouseDown(with: event(.leftMouseDown, col, row, flags, clicks: clicks))
        pane.input.mouseUp(with: event(.leftMouseUp, col, row, flags, clicks: clicks))
    }

    private func drag(_ from: (Int, Int), _ to: (Int, Int), _ flags: NSEvent.ModifierFlags = []) {
        pane.input.mouseDown(with: event(.leftMouseDown, from.0, from.1, flags))
        pane.input.mouseDragged(with: event(.leftMouseDragged, to.0, to.1, flags))
        pane.input.mouseUp(with: event(.leftMouseUp, to.0, to.1, flags))
    }

    private var copied: String? {
        board.clearContents()
        pane.input.copySelection()
        return board.string(forType: .string)
    }

    private func wait(_ s: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func testDraggingSelectsWithAndWithoutTheProgramsMouse() {
        for (mouse, alternate) in [(false, false), (true, false), (true, true)] {
            pane.deselect()
            window.makeFirstResponder(nil)
            sent = []
            show(["erste Zeile hier", "zweite Zeile", "dritte"], mouse: mouse, alternate: alternate)
            // Schon der Klick, der die Tastatur holt, darf markieren.
            drag((0, 0), (6, 1))
            XCTAssertEqual(copied, "erste Zeile hier\nzweite", "\(mouse) \(alternate)")
            XCTAssertEqual(sent, [], "Ziehen geht nie ans Programm")
            drag((6, 0), (11, 0), .shift)
            XCTAssertNotNil(copied)
        }
    }

    func testAClickReachesTheProgramOnceAndTheFocusingClickNot() {
        show(["hallo welt"], mouse: true)
        click(2, 0)
        XCTAssertEqual(sent, [], "der Klick holt nur die Tastatur")
        click(2, 0)
        XCTAssertEqual(sent, ["press", "release"])
        sent = []
        // Ein Zittern bleibt ein Klick.
        let down = event(.leftMouseDown, 2, 0)
        pane.input.mouseDown(with: down)
        pane.input.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged,
            location: NSPoint(x: down.locationInWindow.x + 2, y: down.locationInWindow.y), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        pane.input.mouseUp(with: event(.leftMouseUp, 2, 0))
        XCTAssertEqual(sent, ["press", "release"])
        XCTAssertNil(copied)
        sent = []
        click(7, 0)
        click(7, 0, clicks: 2)
        XCTAssertEqual(copied, "welt")
        XCTAssertEqual(sent, ["press", "release"], "Doppelklick höchstens einmal")
        click(7, 0, clicks: 3)
        XCTAssertEqual(copied, "hallo welt")
        click(1, 0)
        XCTAssertNil(copied, "ein Klick hebt auf")
    }

    func testShiftClickExtendsAndWrappedLinesStayWhole() {
        let long = String(repeating: "abcdefgh ", count: 7).trimmingCharacters(in: .whitespaces)
        show([long, "ende   "])
        drag((0, 0), (5, 0))
        XCTAssertEqual(copied, "abcde")
        click(10, 2, .shift)
        XCTAssertEqual(copied, long + "\nende", "Umbruch ohne Zeilenende, keine Leerzeichen am Ende")
    }

    func testTypingDropsTheSelection() {
        show(["hallo"])
        drag((0, 0), (5, 0))
        pane.input.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        XCTAssertNil(copied)
        XCTAssertFalse(pane.term.selectionActive)
    }

    func testRunningOutputKeepsAnUnchangedSelectionAndDropsAChangedOne() {
        for alternate in [false, true] {
            show(["bleibt so", "", "Status 1"], mouse: true, alternate: alternate)
            drag((0, 0), (9, 0))
            for i in 2...20 {
                pane.output(Data("\u{1b}[3;1HStatus \(i)\u{1b}[K".utf8))
            }
            wait()
            XCTAssertEqual(copied, "bleibt so", "\(alternate)")
            // Neu gezeichnet, dasselbe.
            pane.output(Data("\u{1b}[1;1H\u{1b}[2Kbleibt so".utf8))
            wait()
            XCTAssertEqual(copied, "bleibt so")
            pane.output(Data("\u{1b}[1;1Handeres!!".utf8))
            XCTAssertNil(copied, "nie falschen Text")
            wait()
            XCTAssertFalse(pane.term.selectionActive)
        }
    }

    private func down(_ col: Int, _ row: Int, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        pane.input.mouseDown(with: event(.leftMouseDown, col, row, flags, clicks: clicks))
    }
    private func move(_ col: Int, _ row: Int) { pane.input.mouseDragged(with: event(.leftMouseDragged, col, row)) }
    private func up(_ col: Int, _ row: Int) { pane.input.mouseUp(with: event(.leftMouseUp, col, row)) }

    func testANewSelectionWhileOutputArrivesReplacesTheOldOne() {
        for alternate in [false, true] {
            show(["erste delta", "zweite delta", "Status 1"], mouse: true, alternate: alternate)
            let status = { (i: Int) in self.pane.output(Data("\u{1b}[3;1HStatus \(i)\u{1b}[K".utf8)) }
            drag((0, 0), (11, 0))
            down(0, 1)
            move(3, 1)
            status(2)
            wait()
            move(12, 1)
            status(3)
            up(12, 1)
            wait()
            XCTAssertEqual(copied, "zweite delta", "\(alternate)")
            // Doppel-, Dreifach- und Umschalt+Klick neben einer alten Auswahl.
            for (clicks, flags, expected) in [(2, NSEvent.ModifierFlags(), "delta"), (3, [], "zweite delta")] {
                drag((0, 0), (5, 0))
                down(8, 1, flags, clicks: clicks)
                status(4)
                wait()
                up(8, 1)
                XCTAssertEqual(copied, expected, "\(alternate) \(clicks)")
            }
            drag((0, 0), (5, 0))
            down(6, 1, .shift)
            status(5)
            wait()
            up(6, 1)
            XCTAssertEqual(copied?.hasPrefix("erste delta\nzweite"), true, "\(alternate)")
        }
    }

    func testAChangeUnderARunningDragEndsIt() {
        for alternate in [false, true] {
            for pause in [0.0, 0.3] {
                show(["erste delta", "zweite delta"], mouse: true, alternate: alternate)
                down(0, 0)
                move(5, 0)
                pane.output(Data("\u{1b}[1;1Handre".utf8))
                wait(pause)
                move(11, 0)
                move(12, 1)
                up(12, 1)
                XCTAssertNil(copied, "\(alternate) \(pause)")
                XCTAssertFalse(pane.term.selectionActive)
                // Danach geht es normal weiter.
                drag((0, 1), (6, 1))
                XCTAssertEqual(copied, "zweite")
            }
        }
    }

    func testAnotherFontSizeKeepsAUniqueSelectionOnly() {
        show(["doppelt einmal", "doppelt"])
        drag((8, 0), (14, 0))
        pane.resizeFont(16)
        XCTAssertEqual(copied, "einmal")
        pane.deselect()
        pane.resizeFont(14)
        drag((0, 1), (7, 1))
        pane.resizeFont(16)
        let after = copied
        XCTAssertTrue(after == nil || after == "doppelt")
        if after != nil { XCTAssertEqual(pane.term.getSelection(), "doppelt") }
    }

    func testDraggingAboveTheTopScrollsThroughTheHistory() {
        show((0..<60).map { "zeile \($0)" })
        pane.input.mouseDown(with: event(.leftMouseDown, 8, 9))
        pane.input.mouseDragged(with: event(.leftMouseDragged, 0, -3))
        wait(0.5)
        pane.input.mouseUp(with: event(.leftMouseUp, 0, -3))
        let lines = copied?.split(separator: "\n") ?? []
        XCTAssertGreaterThan(lines.count, 10)
        XCTAssertEqual(lines.last.map(String.init), "zeile 59")
    }

    func testALockedTerminalStillSelects() {
        pane.input.enabled = false
        show(["gesperrt"], mouse: true)
        drag((0, 0), (8, 0))
        XCTAssertEqual(copied, "gesperrt")
        click(1, 0)
        XCTAssertEqual(sent, [])
    }
}
