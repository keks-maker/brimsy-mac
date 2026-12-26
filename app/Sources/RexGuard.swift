import Foundation

/// Sicherung für den Absturz: solange Brimsy die Größe eines Blocks bestimmt,
/// wartet ein eigener kleiner Prozess auf das Ende der Leitung. Kommt es ohne
/// „ok“ (Brimsy ist weg) und gehört der Block niemandem, stellt er die alte
/// Größe wieder her. Gab es einen früheren Besitzer, macht Rex das selbst.
final class RexGuard {
    static let flag = "--rex-guard"
    let process = Process()
    private let pipe = Pipe()

    init?(executable: URL, server: String, block: String, old: (cols: Int, rows: Int), ours: (cols: Int, rows: Int)) {
        process.executableURL = executable
        process.arguments = [Self.flag, server, block, "\(old.cols)", "\(old.rows)", "\(ours.cols)", "\(ours.rows)"]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        // Ist der Wächter schon tot, soll das Schreiben nur fehlschlagen statt
        // Brimsy mit SIGPIPE zu beenden. Gilt nur für diese Leitung.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }
    }

    /// Sauber abgegeben: der Wächter hat nichts zu tun.
    func dismiss() {
        try? pipe.fileHandleForWriting.write(contentsOf: Data("ok\n".utf8))
        try? pipe.fileHandleForWriting.close()
    }

    /// Im Wächterprozess; `args` ohne den Programmnamen. Kehrt nicht zurück.
    static func run(_ args: [String]) -> Never {
        guard args.count == 7, args[0] == flag, let oc = Int(args[3]), let or = Int(args[4]),
              let uc = Int(args[5]), let ur = Int(args[6]) else { exit(2) }
        signal(SIGPIPE, SIG_IGN)
        var got = Data()
        while true {
            let more = FileHandle.standardInput.availableData
            if more.isEmpty { break }
            got.append(more)
        }
        if got.starts(with: Data("ok".utf8)) { exit(0) }
        RexLink.restore(server: args[1], block: args[2], old: (oc, or), ours: (uc, ur))
        exit(0)
    }
}
