import AppKit

#if BRIMSY_UPDATE_TEST
UpdateTest.environment()
#endif

// Ein Helfer startet `Brimsy --helper <id>`: vor allem anderen und ohne AppKit.
let helperExit = brimsy_helper(CommandLine.argc, CommandLine.unsafeArgv.withMemoryRebound(
    to: UnsafePointer<CChar>?.self, capacity: Int(CommandLine.argc)) { $0 })
if helperExit >= 0 { exit(helperExit) }
// Der Wächter über die Größe eines Rex-Blocks, ebenfalls ohne AppKit.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == RexGuard.flag {
    RexGuard.run(Array(CommandLine.arguments.dropFirst()))
}

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--shots"), i + 1 < args.count {
    let out = URL(fileURLWithPath: args[i + 1])
    let lang = args.firstIndex(of: "--lang").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    Shots.choose(lang)
    Shots.run(into: out)
    // Mit Sprache auch die zusammengesetzten Bilder, daneben.
    if let lang { Shots.readme(from: out, into: out.deletingLastPathComponent().appendingPathComponent("readme-" + lang)) }
    exit(0)
}

// Die Testliste von selbst: ohne Fenster, mit eigenen Daten.
if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
    let lang = args.firstIndex(of: "--lang").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    Shots.choose(lang)
    exit(Selftest.run(into: URL(fileURLWithPath: args[i + 1])))
}

// Bilder fürs Video: wie `--shots`, ohne Fenster.
if let i = args.firstIndex(of: "--clip"), i + 1 < args.count {
    Shots.choose(args.firstIndex(of: "--lang").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil })
    Shots.clip(into: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
