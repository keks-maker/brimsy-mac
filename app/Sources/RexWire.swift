import Foundation

/// Die Drahtformate des Rex-Servers, ohne Ein- und Ausgabe.
enum RexWire {
    /// Der Socket-Pfad aus `REX_SERVER`; nur `unix://` (Server auf diesem Mac).
    static func socketPath(_ server: String) -> String? {
        guard server.hasPrefix("unix://"), let path = String(server.dropFirst(7)).removingPercentEncoding,
              path.hasPrefix("/"), path.utf8.count < 104 else { return nil }
        return path
    }

    /// Ein maskierter WebSocket-Rahmen (Client an Server).
    static func frame(_ payload: Data, opcode: UInt8, mask: [UInt8]) -> Data {
        var out = Data([0x80 | opcode])
        let n = payload.count
        if n < 126 {
            out.append(0x80 | UInt8(n))
        } else if n < 65536 {
            out.append(contentsOf: [0x80 | 126, UInt8(n >> 8), UInt8(n & 255)])
        } else {
            out.append(0x80 | 127)
            out.append(contentsOf: (0..<8).map { UInt8((UInt64(n) >> (8 * (7 - $0))) & 255) })
        }
        out.append(contentsOf: mask)
        out.append(contentsOf: payload.enumerated().map { $1 ^ mask[$0 % 4] })
        return out
    }

    /// Ein Rahmen vom Anfang von `buffer`; `nil`, solange er nicht ganz da ist.
    static func parse(_ buffer: inout Data) -> (fin: Bool, opcode: UInt8, payload: Data)? {
        let b = [UInt8](buffer.prefix(10))
        guard b.count >= 2 else { return nil }
        var n = Int(b[1] & 0x7f), at = 2
        if n == 126 {
            guard b.count >= 4 else { return nil }
            n = Int(b[2]) << 8 | Int(b[3])
            at = 4
        } else if n == 127 {
            guard b.count >= 10 else { return nil }
            n = b[2..<10].reduce(0) { $0 << 8 | Int($1) }
            at = 10
        }
        let masked = b[1] & 0x80 != 0
        let total = at + (masked ? 4 : 0) + n
        guard n >= 0, n < 64 << 20, buffer.count >= total else { return nil }
        let start = buffer.startIndex
        var payload = Data(buffer[(start + total - n)..<(start + total)])
        if masked {
            let mask = [UInt8](buffer[(start + at)..<(start + at + 4)])
            payload = Data(payload.enumerated().map { $1 ^ mask[$0 % 4] })
        }
        buffer.removeFirst(total)
        return (b[0] & 0x80 != 0, b[0] & 0x0f, payload)
    }

    /// Der Datenstrom `rex.data.terminal.v1`: zuerst eine Begrüßung, dann ein
    /// binärer Schnappschuss (wird übersprungen), danach die Ausgabe des
    /// Programms, darin Meldungen als `ESC _ rex1;<Zufallszahl>;{json} ESC \`.
    /// Die Zahl steht in der Begrüßung, die Ausgabe kann sie nicht fälschen.
    struct Stream {
        enum Item: Equatable {
            case output(Data)
            case control([String: AnyHashable])
        }

        private var marker: Data?
        private var buffer = Data()
        /// Erst nach der ersten Meldung beginnt die Ausgabe.
        private var started = false
        private var inControl = false

        /// Eine Nachricht des Datenkanals.
        mutating func feed(_ message: Data) -> [Item] {
            guard let marker else {
                guard message.count == 32, message.first == 0x81 else { return [] }
                let nonce = message.suffix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                self.marker = Data("\u{1b}_rex1;\(nonce);".utf8)
                return []
            }
            buffer.append(message)
            var out: [Item] = []
            while !buffer.isEmpty {
                if inControl {
                    guard let end = buffer.range(of: Data("\u{1b}\\".utf8)) else { break }
                    let body = buffer[buffer.startIndex..<end.lowerBound]
                    if let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: AnyHashable] {
                        out.append(.control(json))
                    }
                    buffer = Data(buffer[end.upperBound...])
                    inControl = false
                } else if let found = buffer.range(of: marker) {
                    if started, found.lowerBound > buffer.startIndex {
                        out.append(.output(Data(buffer[buffer.startIndex..<found.lowerBound])))
                    }
                    buffer = Data(buffer[found.upperBound...])
                    inControl = true
                    started = true
                } else {
                    // Ein angefangenes Kennzeichen am Ende bleibt liegen.
                    var keep = min(marker.count - 1, buffer.count)
                    while keep > 0, !marker.starts(with: buffer.suffix(keep)) { keep -= 1 }
                    let ready = buffer.count - keep
                    if ready > 0 {
                        if started { out.append(.output(Data(buffer.prefix(ready)))) }
                        buffer = Data(buffer.suffix(keep))
                    }
                    break
                }
            }
            return out
        }
    }

    /// Von einer sehr langen Vorgeschichte nur Anfang (Modi, Farben) und Ende.
    static func join(head: Data, tail: Data) -> Data {
        var prefix = Data()
        var i = head.startIndex
        // Nur die führenden Steuerfolgen: ESC … bis zum ersten sichtbaren Zeichen.
        while i < head.endIndex, head[i] == 0x1b {
            var j = i + 1
            guard j < head.endIndex else { break }
            if head[j] == 0x5b {  // CSI
                j += 1
                while j < head.endIndex, !(0x40...0x7e).contains(head[j]) { j += 1 }
            } else if head[j] == 0x5d {  // OSC bis BEL oder ST
                while j < head.endIndex, head[j] != 0x07, !(head[j] == 0x5c && head[j - 1] == 0x1b) { j += 1 }
            } else {
                while j < head.endIndex, (0x20...0x2f).contains(head[j]) { j += 1 }
            }
            guard j < head.endIndex else { break }
            prefix.append(head[i...j])
            i = j + 1
        }
        let cut = tail.range(of: Data("\r\n".utf8)).map { Data(tail[$0.upperBound...]) } ?? tail
        return prefix + Data("\u{1b}[0m".utf8) + cut
    }

    /// Alle `pid`-Werte einer Antwort von `process`.
    static func pids(in value: Any) -> Set<Int32> {
        if let map = value as? [String: Any] {
            var out = Set<Int32>()
            for (k, v) in map {
                if k == "pid", let n = v as? Int, n > 1 { out.insert(Int32(truncatingIfNeeded: n)) }
                out.formUnion(pids(in: v))
            }
            return out
        }
        return (value as? [Any])?.reduce(into: Set<Int32>()) { $0.formUnion(pids(in: $1)) } ?? []
    }

    /// Läuft der Helfer wirklich in diesem Block? `helper`: er und seine Eltern.
    static func runs(_ helper: [Int32], in process: Any) -> Bool {
        !pids(in: process).isDisjoint(with: helper.filter { $0 > 1 })
    }
}
